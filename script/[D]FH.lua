script_name('Family Helper')
script_description('Помощник заместителя семьи для Arizona RP (PC и Arizona Mobile)')
script_author('Roman Kovalenko')
script_version('6.0')

--[[
  Dominate Fam Helper — помощник заместителя семьи Dominante (Arizona RP, MoonLoader / MonetLoader, mimgui).
  Автор: Roman Kovalenko. Кодировка файла: UTF-8.

  СТРУКТУРА ФАЙЛА (части идут подряд, порядок важен — Lua видит только то, что объявлено выше):
    1. Настройки и утилиты — библиотеки, кодировки U/G, настройки cfg (defaults, миграции, load/save), журнал.
    2. Состояние и очередь — паттерны PAT, состояние RT, трекер приглашений, очередь исходящих сообщений.
    3. Логика — действия A.*, диалог /fmembers, модерация, разбор сообщений сервера, диалог /stats.
    4. Команды и цикл — биндер, /fh /fi /stop ..., авто-пиар, авто-инвайт, МП, вход и реконнект, обновление
       с GitHub, main().
    5. Интерфейс: основа — тема, примитивы (кнопки, поля, карточки), старые страницы, окна, пилюля.
    6. Интерфейс по макету — шторка «Инвайт/Наказать», тосты, Главная, Радар, Состав, События/МП,
       страница обновления и СБОРКА шести вкладок.

  СОГЛАШЕНИЯ
    * Все строки в памяти (настройки, чат, паттерны) — CP1251, как отдаёт игра.
    * U(s) — CP1251 -> UTF-8 (для imgui и для файлов); G(s) — UTF-8 -> CP1251 (литералы исходника -> чат/паттерны).
      Литералы внутри imgui-вызовов (части 5–6) остаются в UTF-8 и U() не требуют.
    * Все серверные паттерны собраны в таблице PAT: если формат сообщения Arizona изменится, правится одно место.
    * Всё, что скрипт отправляет в чат, идёт только через очередь q_push (общая пауза против «Не флуди»).
    * Лимит LuaJIT — 200 локальных переменных на функцию и 60 upvalue: новые функции прячем в do ... end
      блоки либо кладём в таблицы X (интерфейс) и RT (состояние).
    * Настройки хранятся в moonloader/config/FamilyHelper/Settings.json (раз в минуту и при выгрузке).
]]

-- Загрузка библиотек. encoding.default = CP1251 — кодировка, в которой игра отдаёт и принимает текст.
pcall(require, 'lib.moonloader')
local encoding = require('encoding')
encoding.default = 'CP1251'
local U8   = encoding.UTF8
local ffi  = require('ffi')
local sampev = require('samp.events')
local imgui  = require('mimgui')
-- защита от «случайных нажатий» после прокрутки пальцем: пока идёт перетаскивание, клики по кнопкам игнорируются
-- Защита от случайных нажатий после прокрутки пальцем: пока идёт перетаскивание (FH_GUARD.block),
-- прокси imgui гасит срабатывание кнопок, чекбоксов и селекторов.
FH_GUARD = { block = false }
do
    local real = imgui
    local function g(name)
        return function(...)
            local r = real[name](...)
            if r and FH_GUARD.block then return false end
            return r
        end
    end
    local proxy = {}
    for _, n in ipairs({ 'Button', 'InvisibleButton', 'SmallButton', 'Selectable', 'Checkbox' }) do proxy[n] = g(n) end
    imgui = setmetatable(proxy, { __index = real })
end

-- true на MonetLoader (Arizona Mobile): там часть функций PC-версии недоступна.
local IS_MONET = (MONET_VERSION ~= nil)

---------------------------------------------------------------- ENCODING / STRING UTILS
-- U() — CP1251 -> UTF-8 для imgui и файлов; lower1251() — нижний регистр с кириллицей. Оба кэшируют результат,
-- чтобы не перекодировать одни и те же строки каждый кадр.
local U, lower1251
do
local U_cache, U_n = {}, 0
function U(s)
    if s == nil then return '' end
    if type(s) ~= 'string' then s = tostring(s) end
    local r = U_cache[s]
    if r then return r end
    local ok, v = pcall(U8, s)
    r = ok and v or s
    if U_n > 4000 then U_cache, U_n = {}, 0 end
    U_cache[s] = r; U_n = U_n + 1
    return r
end
end
-- G() — UTF-8 (литерал из исходника) -> CP1251 (для чата и паттернов).
local function G(s)
    if s == nil then return '' end
    s = tostring(s)
    local ok, r = pcall(function() return U8:decode(s) end)
    return ok and r or s
end

-- Обрезка пробелов по краям.
local function trim(s)
    return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end
-- Удаляет цветовые коды {RRGGBB}.
local function strip(s)
    return (tostring(s or ''):gsub('{%x%x%x%x%x%x}', ''))
end
do
local LW_cache, LW_n = {}, 0
function lower1251(s)
    s = tostring(s or '')
    local r = LW_cache[s]
    if r then return r end
    r = s:gsub('[\192-\223\168]', function(c)
        local b = c:byte()
        if b == 168 then return '\184' end
        return string.char(b + 32)
    end)
    r = r:lower()
    if LW_n > 3000 then LW_cache, LW_n = {}, 0 end
    LW_cache[s] = r; LW_n = LW_n + 1
    return r
end
end
-- Первая буква заглавная (с учётом кириллицы CP1251).
local function ucfirst(s)
    s = tostring(s or '')
    if s == '' then return s end
    local b = s:byte(1)
    if b >= 224 and b <= 255 then return string.char(b - 32) .. s:sub(2) end
    if b == 184 then return '\168' .. s:sub(2) end
    return s:sub(1, 1):upper() .. s:sub(2)
end
-- Список слов строки в нижнем регистре (для модерации и поиска фраз).
local function words(s)
    local t = {}
    for w in lower1251(s):gmatch('[%w\192-\255\168\184]+') do t[#t + 1] = w end
    return t
end
-- Число с точками-разделителями тысяч: 1234567 -> 1.234.567.
local function money(n)
    n = math.floor(tonumber(n) or 0)
    local neg = n < 0
    local s = tostring(math.abs(n))
    s = s:reverse():gsub('(%d%d%d)', '%1.'):reverse()
    s = s:gsub('^%.', '')
    return (neg and '-' or '') .. s
end
-- Из строки оставляет только цифры и возвращает число.
local function num_from(s)
    return tonumber((tostring(s or ''):gsub('[^%d]', ''))) or 0
end
-- Разбивает текст на непустые строки.
local function split_lines(text)
    local t = {}
    for raw in (tostring(text or '') .. '\n'):gmatch('(.-)\r?\n') do
        local line = trim(raw)
        if line ~= '' then t[#t + 1] = line end
    end
    return t
end

-- транслит ник -> по-русски (для РП-обращений)
-- Транслит ника в русский вид для РП-обращений (Roman_Kovalenok -> Роман Коваленок).
-- Сначала сочетания (sh, ch, ...), затем одиночные буквы.
local TR_DI, TR_ONE
do
    local di = {
        {'shch','щ'},{'sch','щ'},{'sh','ш'},{'ch','ч'},{'zh','ж'},{'kh','х'},{'ts','ц'},{'th','т'},
        {'ph','ф'},{'ck','к'},{'ya','я'},{'yu','ю'},{'yo','ё'},{'ey','ей'},{'ay','ай'},{'oy','ой'},
        {'ee','и'},{'oo','у'},{'ie','и'},{'ou','ау'},
    }
    local one = {
        a='а',b='б',d='д',e='е',f='ф',g='г',h='х',i='и',j='дж',k='к',l='л',m='м',n='н',o='о',
        p='п',q='к',r='р',s='с',t='т',u='у',v='в',w='в',x='кс',z='з',
    }
    TR_DI, TR_ONE = {}, {}
    for _, p in ipairs(di) do TR_DI[#TR_DI + 1] = {p[1], G(p[2])} end
    for k, v in pairs(one) do TR_ONE[k] = G(v) end
end
-- Транслит одной части ника.
local function translit_part(s)
    s = s:lower()
    local out, i, n = {}, 1, #s
    while i <= n do
        local done = false
        for _, p in ipairs(TR_DI) do
            if s:sub(i, i + #p[1] - 1) == p[1] then out[#out + 1] = p[2]; i = i + #p[1]; done = true; break end
        end
        if not done then
            local c = s:sub(i, i)
            if c == 'c' then
                local nx = s:sub(i + 1, i + 1)
                out[#out + 1] = G((nx == 'e' or nx == 'i' or nx == 'y') and 'с' or 'к')
            elseif c == 'y' then
                local pv = s:sub(i - 1, i - 1)
                if pv:match('[aeiou]') then out[#out + 1] = G('й') else out[#out + 1] = G('и') end
            elseif c == 'e' and i == 1 then
                out[#out + 1] = G('э')
            elseif TR_ONE[c] then
                out[#out + 1] = TR_ONE[c]
            else
                out[#out + 1] = c
            end
            i = i + 1
        end
    end
    return ucfirst(table.concat(out))
end
-- Ник -> русская форма; части, не похожие на слова, остаются как есть. only_first — только имя.
local function ru_nick(nick, only_first)
    nick = tostring(nick or '')
    local parts = {}
    for p in nick:gmatch('[^_]+') do
        local ok = p:match('^[%a]+$') ~= nil
        if ok then
            local l = p:lower()
            if not l:find('[aeiouy]') or l:find('[^aeiouy][^aeiouy][^aeiouy][^aeiouy]') or l:find('(.)%1%1') then ok = false end
        end
        parts[#parts + 1] = ok and translit_part(p) or p
    end
    if only_first then return parts[1] or '' end
    return table.concat(parts, ' ')
end

---------------------------------------------------------------- PATHS / STORAGE
-- Пути: настройки и журнал лежат в moonloader/config/FamilyHelper. F_OLD — настройки старого хелпера v3 (для переноса).
local ROOT = getWorkingDirectory():gsub('\\', '/')
local DIR  = ROOT .. '/config/FamilyHelper'
local F_CFG, F_LOG = DIR .. '/Settings.json', DIR .. '/Journal.json'
local F_OLD = ROOT .. '/Family Helper/Settings.json'

-- Создаёт каталог, если его нет.
local function ensure_dir(p)
    if doesDirectoryExist and doesDirectoryExist(p) then return end
    if createDirectory then pcall(createDirectory, p) end
    local ok, lfs = pcall(require, 'lfs')
    if ok and lfs then pcall(lfs.mkdir, p) end
end
ensure_dir(ROOT .. '/config'); ensure_dir(DIR)

-- Глубокая копия таблицы с применением f ко всем строкам (используется для конвертации кодировок).
local function deep_conv(t, f, seen)
    if type(t) == 'string' then return f(t) end
    if type(t) ~= 'table' then return t end
    seen = seen or {}
    if seen[t] then return t end
    seen[t] = true
    local r = {}
    for k, v in pairs(t) do r[k] = deep_conv(v, f, seen) end
    return r
end
-- Добавляет в t недостающие поля из умолчаний d (рекурсивно, списки не трогает).
local function merge_defaults(t, d)
    for k, v in pairs(d) do
        if t[k] == nil then
            t[k] = deep_conv(v, function(x) return x end)
        elseif type(v) == 'table' and type(t[k]) == 'table' and v[1] == nil then
            merge_defaults(t[k], v)
        end
    end
end
-- Читает файл целиком (nil, если нет).
local function read_file(p)
    local f = io.open(p, 'rb')
    if not f then return nil end
    local s = f:read('*a'); f:close()
    return s
end
-- Безопасная запись: во временный файл, затем подмена.
local function write_file(p, s)
    local tmp = p .. '.tmp'
    local f = io.open(tmp, 'wb')
    if not f then f = io.open(p, 'wb'); if not f then return false end; f:write(s); f:close(); return true end
    f:write(s); f:close()
    os.remove(p)
    if not os.rename(tmp, p) then
        local g = io.open(p, 'wb'); if g then g:write(s); g:close() end
    end
    return true
end

---------------------------------------------------------------- DEFAULTS
-- Настройки по умолчанию. Это же описание структуры cfg:
-- me — профиль; ui — вид; invite — набор; welcome/level/quest — поздравления; mod — автомодерация;
-- rc — реконнект и автовход; pr — авто-пиар (items: on, t, cd, gap); binder — свои команды; blacklist, ranks, ledger — данные.
local function defaults()
    local d = {
        ver = 10,
        me = { name = '', nick = '', rank = 8, family = 'Dominante', tag = '[Dominante]', female = false },
        ui = { scale = 0, r = 0.36, g = 0.62, b = 1.0, alpha = 0.96, light = false, acc = 6,
               tr_on = true, tr_px = 0.745, tr_py = 0.2, tr_n = 5, dock_auto = true,
               fb = true, fb_x = 40, fb_y = 300, fb_size = 1.0, radius = 15, min_lvl = 0 },
        chat_fmt = true,
        spawn_delay = 30,
        invite = {
            kw_on = true,
            kw = { 'инв', 'инвайт', 'инвайт пж', 'можно в фам', 'прими', 'хочу в фам', 'возьми в семью', 'прими в семью' },
            auto_on = false, radius = 5, delay = 5, repeat_sec = 60, refuse_cd = 300, max_tries = 3,
            rp = '/me достаёт из кармана телефон и открывает базу данных семьи\n/me проверяет информацию о человеке напротив\n/do Информация проверена.\n/todo Добро пожаловать в нашу семью!*улыбаясь\n/faminvite {arg_id}',
            rp_delay = 1.5,
            time_on = true,
            time_text = '/time',
        },
        welcome = { on = true, only_mine = true, fam = true, idx = 0, v = {
            { d = 1.5, t = 'Добро пожаловать в семью {family_name}, {player_name}!\nОзнакомься с правилами и чувствуй себя как дома.\nПо вопросам пиши в /fam, поможем!' },
            { d = 1.5, t = '{player_name}, рады видеть тебя среди нас!\nСемья {family_name} — это команда. Добро пожаловать!' },
            { d = 1.5, t = 'Новый участник в рядах {family_name} — {player_name}!\nБудь активен, помогай своим, и всё будет отлично.' },
        } },
        level = { on = true, fam = true, idx = 0, window = 3, v = {
            { d = 2.0, t = 'Поздравляю с новым уровнем, {player_name}!\nТак держать!' },
            { d = 2.0, t = '{player_name}, отличный рост! Уровень повышен, прокачка идёт!' },
        }, many = 'Ребята, молодцы! {names} повысили уровень! Так держать!\n{names} — поздравляю с новым уровнем! Прокачка идёт!\nОтличная работа, {names}! Уровни растут, продолжайте!' },
        quest = { on = false, fam = true, idx = 0, v = {
            { d = 1.5, t = 'Спасибо за выполнение задания, {player_name}!' },
        } },
        mod = { insults = false, spam = false, flood = false, notify_only = true,
                t_insults = 60, t_spam = 30, t_flood = 30, flood_n = 5, flood_sec = 15, max_per_min = 3 },
        piar = {},
        rc = { on = false, on_kicked = true, on_banned = false, on_rejected = true, on_password = false, delay = 5,
               auto_login = false, login = '', password = '', spawn = 0, spawn_json = '' },
        pr = { on = false, jit = 3, cd_vr = 61, cd_al = 61, cd_s = 40, items = {
            { on = true, cd = 0, gap = 7, t = '/fam Новички, чат семьи — /fam, чат альянса — /al' },
            { on = true, cd = 0, gap = 7, t = '/fam Большая просьба: 1-6 ранги, вся реклама — в /al' },
            { on = true, cd = 0, gap = 12, t = '/vr Приму в семью "{family_name}" [full][альянс][СМИ СФ][Фам.поместье][Автопарк 150ккк]. Але 974' },
            { on = true, cd = 0, gap = 7, t = '/fam Вводи мой промокод в /ref #Luna и получай 500 аз, 3й ранг в семье и ещё много плюшек!' },
            { on = true, cd = 0, gap = 7, t = '/fam Поставь фамилию Moon и получи 4й ранг бесплатно!' },
            { on = true, cd = 0, gap = 7, t = '/fam За вступление в дс семьи выдам 3й ранг — бесплатно!' },
            { on = true, cd = 0, gap = 12, t = '/al Богатство любит смелых. Рискнёшь испытать удачу в 165 Баре?' },
            { on = true, cd = 0, gap = 7, t = '/fam Ссылка на дс семьи: /fammenu — 1й пункт' },
            { on = true, cd = 0, gap = 7, t = '/fam В дс семьи открыт раздел "Отдам даром", там люди дарят разные вещи!' },
            { on = true, cd = 0, gap = 7, t = '/fam В дс семьи открыты заявления на пост заместителя семьи' },
            { on = true, cd = 0, gap = 12, t = '/s Приму в топ семью с шикарным автопарком и дам на ход ноги!' },
            { on = true, cd = 0, gap = 7, t = '/fam Есть повышение по семейным квестам' },
            { on = true, cd = 0, gap = 7, t = '/fam По возможности выполняйте хоть по 1 фам.квесту — поможем качнуть лвл семьи и забрать топы!' },
            { on = true, cd = 0, gap = 12, t = '/vr Приму в СМИ СФ на 5й ранг — бесплатно. Але 974' },
            { on = true, cd = 0, gap = 7, t = '/fam Повышение с 1 на 7й ранг — 15кк' },
            { on = true, cd = 0, gap = 7, t = '/fam Повышение с 1 на 8й ранг — 35кк' },
            { on = true, cd = 0, gap = 7, t = '/fam Стоимость тега 2кк, для 7+ ранга бесплатно, максимум 7 букв' },
            { on = true, cd = 0, gap = 12, t = '/vr Здесь каждая ставка может изменить твою историю. 165 Бар ждёт тебя!' },
            { on = true, cd = 0, gap = 7, t = '/fam Наше поместье — /findihouse 1512, там метка автопарка' },
            { on = true, cd = 0, gap = 7, t = '/fam Для смены появления в доме семьи пропиши /setspawn и выбери семейную квартиру' },
            { on = true, cd = 0, gap = 12, t = '/vr Сдам ранги в СМИ СФ 6-7. Принимаем на 5й ранг — бесплатно' },
            { on = true, cd = 0, gap = 7, t = '/fam В /findibiz 61 скидка на бензин семье 50 процентов' },
            { on = true, cd = 0, gap = 7, t = '/fam Желающие вступить в СМИ СФ на 5й ранг есть?' },
            { on = true, cd = 0, gap = 12, t = '/vr СМИ г. Сан-Фиерро ждёт ваши объявления!' }
        } },
        binder = {
            { cmd = 'fzd',  desc = 'Приветствие', arg = 'id', d = 1.5, on = true, menu = true,
              t = 'Здравствуйте, {get_ru_nick}!\nЯ {my_name} из семьи {family_name}.\nЧем могу помочь?' },
            { cmd = 'fsob', desc = 'Собеседование', arg = 'id', d = 1.5, on = true, menu = true,
              t = 'Здравствуйте, {get_ru_nick}!\nЯ {my_name} — {my_rank} семьи {family_name}.\nВы хотите вступить в нашу семью?\nРасскажите немного о себе.' },
            { cmd = 'fkik', desc = 'Кик (РП)', arg = 'id', d = 1.5, on = true, menu = false,
              t = '/me достаёт телефон и открывает базу данных семьи\n/me удаляет информацию о члене семьи\n/famuninvite {arg_id}' },
            { cmd = 'frank', desc = 'Повышение (РП)', arg = 'id', d = 1.5, on = true, menu = false,
              t = '/me открывает базу данных семьи\n/me вносит изменения в данные\n/do Изменения сохранены.' },
            { cmd = 'fwarn', desc = 'Выговор в /fam', arg = 'id', d = 1.5, on = true, menu = false,
              t = '/fam Участнику {get_ru_nick} выносится предупреждение.\n/fam При повторном нарушении — исключение.' },
            { cmd = 'fobj', desc = 'Общий сбор', arg = 'none', d = 1.3, on = true, menu = false,
              t = '/fam ВНИМАНИЕ! ОБЩИЙ СБОР!\n/fam Все участники, подойдите ко мне!' },
            { cmd = 'fon', desc = 'Перекличка', arg = 'none', d = 1.5, on = true, menu = false,
              t = '/fam Кто онлайн? Отпишитесь +' },
        },
        blacklist = {},
        bl_fam = true,
        ranks = {
            'Новичок', 'Участник', 'Старший', 'Ветеран', 'Офицер',
            'Старший офицер', 'Капитан', 'Заместитель', 'Со-лидер', 'Лидер',
        },
        auto_tag = false,
        -- События / МП. Время — по МСК (tz = смещение от UTC в часах), notify_min — за сколько минут писать в /fam,
        -- core_rank — ранг «основного состава», cmds — готовые команды для /fam (name — подпись кнопки, t — текст).
        mp = {
            tz = 3, notify = true, notify_min = 5, core_rank = 6,
            call  = '/fam [MP] Общий сбор состава! Всем быть через 3 минуты!',
            label = '/fam [GPS] Общая метка сбора состава Dominate!',
            events = {
                { name = 'Семейный МП', h = 19, m = 0, on = true },
                { name = 'Злов. дворец', h = 20, m = 0, on = true },
                { name = 'Лагерь банд', h = 21, m = 0, on = true },
            },
            cmds = {
                { name = 'Выезд на точку', t = '/fam [MP] Выдвигаемся на точку! Держим строй и слушаем замов!' },
                { name = 'Фулл армор / маски', t = '/fam [MP] Закуп: фулл броня, оружие, маска и аптечки!' },
                { name = 'Занять позиции', t = '/fam [MP] Занимаем позиции по периметру, работаем по фокусу!' },
                { name = 'Регрупп', t = '/fam [MP] Регрупп срочно! Берём фам транспорт!' },
                { name = 'Отбой / Стоп', t = '/fam [MP] Отбой по точке! Ждём следующего приказа в рации.' },
            },
        },
        upd = { auto = true },          -- обновление с GitHub: проверять при запуске
        off_days = 7,
        bank_alert = 0,
        ledger = {},
        pay_log = {},
        inv_session_total = 0,
    }
    return deep_conv(d, G)
end

-- cfg — текущие настройки; dirty_cfg — признак «есть несохранённые изменения» (mark() ставит его).
local cfg = defaults()
local dirty_cfg, dirty_log = false, false
-- Пометить настройки изменёнными: сохранятся при следующем автосохранении (раз в минуту).
local function mark() dirty_cfg = true end

-- Сохраняет cfg в Settings.json (строки конвертируются в UTF-8).
local function save_cfg()
    local ok, js = pcall(encodeJson, deep_conv(cfg, U))
    if ok and js then write_file(F_CFG, js); dirty_cfg = false end
end

---------------------------------------------------------------- MIGRATION FROM v3.x
-- Разовый перенос настроек старого хелпера v3.x в новую структуру.
local function migrate_v3(o, n)
    local function join(items)
        local t = {}
        for _, it in ipairs(items or {}) do
            if it.text and it.text ~= '' then t[#t + 1] = it.text end
        end
        return table.concat(t, '\n')
    end
    local function variants(src, dst)
        if type(src) ~= 'table' then return end
        local out = {}
        for _, v in ipairs(src.variants or {}) do
            local it = v.items or {}
            if #it > 0 then out[#out + 1] = { d = tonumber(it[1].waiting) or 1.5, t = join(it) } end
        end
        if #out == 0 and src.items and #src.items > 0 then
            out[1] = { d = tonumber(src.items[1].waiting) or 1.5, t = join(src.items) }
        end
        if #out > 0 then dst.v = out end
        if src.use_fam ~= nil then dst.fam = src.use_fam and true or false end
    end
    local fi, g = o.family_info or {}, o.general or {}
    n.me.name = fi.my_name or n.me.name
    n.me.family = fi.family_name or n.me.family
    n.me.tag = fi.family_tag or n.me.tag
    n.me.rank = tonumber(fi.my_rank_number) or n.me.rank
    if g.auto_welcome ~= nil then n.welcome.on = g.auto_welcome and true or false end
    if g.auto_congrats ~= nil then n.level.on = g.auto_congrats and true or false end
    if g.auto_keyword_invite ~= nil then n.invite.kw_on = g.auto_keyword_invite and true or false end
    if g.auto_invite ~= nil then n.invite.auto_on = g.auto_invite and true or false end
    n.invite.radius = tonumber(g.auto_invite_radius) or n.invite.radius
    if type(g.keyword_invite_list) == 'table' and #g.keyword_invite_list > 0 then n.invite.kw = g.keyword_invite_list end
    n.mod.insults = g.auto_mute_insults and true or false
    n.mod.spam = g.auto_mute_spam and true or false
    n.mod.flood = g.auto_mute_flood and true or false
    n.mod.t_insults = tonumber(g.auto_mute_insults_time) or n.mod.t_insults
    n.mod.t_spam = tonumber(g.auto_mute_spam_time) or n.mod.t_spam
    n.mod.t_flood = tonumber(g.auto_mute_flood_time) or n.mod.t_flood
    n.pay.inv = tonumber(g.invite_price_normal) or n.pay.inv
    n.pay.inv_bonus = tonumber(g.invite_price_bonus) or n.pay.inv_bonus
    n.pay.inv_bonus_from = tonumber(g.invite_bonus_threshold) or n.pay.inv_bonus_from
    n.pay.quest = tonumber(o.quest_reward_amount) or n.pay.quest
    n.pay.talon = tonumber(o.talon_reward_amount) or n.pay.talon
    n.pay.coin = tonumber(o.coin_reward_amount) or n.pay.coin
    if type(o.interface) == 'table' then
        n.ui.r = o.interface.accent_r or n.ui.r
        n.ui.g = o.interface.accent_g or n.ui.g
        n.ui.b = o.interface.accent_b or n.ui.b
    end
    if g.float_btn_x then n.ui.fb_x = g.float_btn_x; n.ui.fb_y = g.float_btn_y or n.ui.fb_y end
    if g.float_btn_enable ~= nil then n.ui.fb = g.float_btn_enable and true or false end
    if type(o.rp_invite) == 'table' and o.rp_invite.text then
        n.invite.rp = (o.rp_invite.text:gsub('&', '\n'))
        n.invite.rp_delay = tonumber(o.rp_invite.waiting) or n.invite.rp_delay
    end
    variants(o.welcome, n.welcome)
    variants(o.congrats, n.level)
    if type(o.quest_congrats) == 'table' then
        variants(o.quest_congrats, n.quest)
        n.quest.on = o.quest_congrats.enabled and true or false
    end
    if type(o.piar_templates) == 'table' and #o.piar_templates > 0 then
        n.piar = {}
        for _, t in ipairs(o.piar_templates) do
            local every = tonumber(t.auto_interval) or 300
            n.piar[#n.piar + 1] = {
                name = t.name or '', on = t.enable ~= false, auto = t.auto and true or false,
                every = every, jitter = math.max(0, (tonumber(t.auto_interval_max) or 0) - every),
                d = tonumber(t.waiting) or 1.5, t = table.concat(t.lines or {}, '\n'),
            }
        end
    end
    local bind = {}
    for _, c in ipairs(o.commands or {}) do
        if not c.deleted then
            local a = c.arg or ''
            local arg = (a == '{arg_id}' and 'id') or (a == '{arg}' and 'text') or (a == '{arg_id} {arg2}' and 'id_text') or 'none'
            bind[#bind + 1] = { cmd = c.cmd or '', desc = c.description or '', arg = arg,
                d = tonumber(c.waiting) or 1.5, on = c.enable ~= false, menu = (arg == 'id'),
                t = ((c.text or ''):gsub('&', '\n')) }
        end
    end
    for _, it in ipairs(o.interactions or {}) do
        bind[#bind + 1] = { cmd = '', desc = it.name or '', arg = 'id', d = tonumber(it.waiting) or 1.5,
            on = true, menu = true, t = table.concat(it.lines or {}, '\n') }
    end
    if #bind > 0 then n.binder = bind end
    if type(o.blacklist) == 'table' then
        for _, b in ipairs(o.blacklist) do
            if b.name and b.name ~= '' then
                n.blacklist[#n.blacklist + 1] = { name = b.name, reason = b.reason or '', date = b.date or '' }
            end
        end
    end
    if type(o.auto_tags) == 'table' then
        for _, at in ipairs(o.auto_tags) do
            local r = tonumber(at.rank)
            if r and r >= 1 and r <= 10 and at.tag and at.tag ~= '' then n.ranks[r] = at.tag end
        end
    end
    -- учёт
    local function L(nick)
        local e = n.ledger[nick]
        if not e then e = { inv = 0, quest = 0, talon = 0, coin = 0, u_inv = 0, u_quest = 0, u_talon = 0, u_coin = 0 }; n.ledger[nick] = e end
        return e
    end
    for nick, s in pairs(o.invite_stats or {}) do
        local e = L(nick); e.inv = tonumber(s.total) or 0
        e.dk, e.wk, e.mk = s.day_key, s.week_key, s.month_key
        e.day, e.week, e.month = tonumber(s.today) or 0, tonumber(s.week) or 0, tonumber(s.month) or 0
    end
    for nick, c in pairs(o.quests_stats or {}) do L(nick).quest = tonumber(c) or 0 end
    for nick, c in pairs(o.talons_stats or {}) do L(nick).talon = tonumber(c) or 0 end
    for nick, c in pairs(o.coins_stats or {}) do L(nick).coin = tonumber(c) or 0 end
    if n.me.name ~= '' and tonumber(g.invite_unpaid) then L(n.me.name).u_inv = tonumber(g.invite_unpaid) end
end

-- Загрузка настроек: читает файл, дополняет умолчаниями и последовательно применяет миграции по cfg.ver (5..10).
-- При первом запуске пробует перенести настройки v3.x.
local function load_cfg()
    local s = read_file(F_CFG)
    if s and s ~= '' then
        local ok, t = pcall(decodeJson, s)
        if ok and type(t) == 'table' then
            cfg = deep_conv(t, G)
            merge_defaults(cfg, defaults())
            if (tonumber(cfg.ver) or 0) < 5 then   -- миграция на v4.1: новые умолчания
                local d = defaults()
                cfg.ui.r, cfg.ui.g, cfg.ui.b, cfg.ui.alpha = d.ui.r, d.ui.g, d.ui.b, d.ui.alpha
                cfg.invite.time_text = d.invite.time_text
                cfg.invite.delay = d.invite.delay
                cfg.ver = 5; dirty_cfg = true
            end
            if (tonumber(cfg.ver) or 0) < 6 then   -- v4.2: чёрная тема, палитра акцентов, позиция плашки
                local d = defaults()
                cfg.ui.acc, cfg.ui.alpha, cfg.ui.light = 1, d.ui.alpha, false
                cfg.ui.tr_px, cfg.ui.tr_py, cfg.ui.dock_auto = d.ui.tr_px, d.ui.tr_py, true
                cfg.ver = 6; dirty_cfg = true
            end
            if (tonumber(cfg.ver) or 0) < 7 then   -- v4.7: убираем стоковые шаблоны пиара (теперь авто-пиар по порядку)
                local keep = {}
                for _, p in ipairs(cfg.piar or {}) do
                    if p.name ~= G('Пиар /s') and p.name ~= G('Пиар /vr') then keep[#keep + 1] = p end
                end
                cfg.piar = keep
                cfg.ver = 7; dirty_cfg = true
            end
            if (tonumber(cfg.ver) or 0) < 8 then   -- v4.10: авто-пиар — отдельные сообщения со своими КД и паузами
                cfg.pr.fam, cfg.pr.glob, cfg.pr.fam_gap, cfg.pr.glob_gap, cfg.pr.fam_jit = nil, nil, nil, nil, nil
                cfg.ver = 8; dirty_cfg = true
            end
            if (tonumber(cfg.ver) or 0) < 9 then   -- v5.2: акцент по умолчанию — янтарь (как в оригинальном хелпере), «Деньги» заменены на «Инструменты»
                cfg.ui.acc = 6
                cfg.ver = 9; dirty_cfg = true
            end
            if (tonumber(cfg.ver) or 0) < 10 then  -- v6.0: дизайн по макету — акцент Crimson, верхняя пилюля (новое положение)
                cfg.ui.acc = 1; cfg.ui.fbv = nil
                cfg.ver = 10; dirty_cfg = true
            end
            return
        end
    end
    -- первый запуск: пробуем перенести настройки v3.x
    local old = read_file(F_OLD)
    if old and old ~= '' then
        local ok, t = pcall(decodeJson, old)
        if ok and type(t) == 'table' then
            local ok2 = pcall(migrate_v3, t, cfg)
            if ok2 then dirty_cfg = true end
        end
    end
end
load_cfg()

-- чистим следы старой семьи (Grozzy), пришедшие из перенесённых настроек v3.x: тексты возвращаются к умолчаниям Dominante
do
    local BAD1, BAD2 = 'grozzy', G('гроззи')
    local function bad(v)
        if type(v) == 'string' then
            local l = lower1251(v)
            return l:find(BAD1, 1, true) ~= nil or l:find(BAD2, 1, true) ~= nil
        elseif type(v) == 'table' then
            for _, x in pairs(v) do if bad(x) then return true end end
        end
        return false
    end
    local d, changed = defaults(), false
    for _, k in ipairs({ 'welcome', 'level', 'quest', 'binder', 'piar', 'mod', 'pr', 'ranks' }) do
        if bad(cfg[k]) then cfg[k] = d[k]; changed = true end
    end
    for k, v in pairs(cfg.invite or {}) do
        if bad(v) and d.invite[k] ~= nil then cfg.invite[k] = d.invite[k]; changed = true end
    end
    for k, v in pairs(cfg.me or {}) do
        if bad(v) and d.me[k] ~= nil then cfg.me[k] = d.me[k]; changed = true end
    end
    for k, v in pairs(cfg) do
        if type(v) == 'table' and k ~= 'ledger' and k ~= 'pay_log' and k ~= 'blacklist' and k ~= 'ui' and d[k] ~= nil and bad(v) then
            cfg[k] = d[k]; changed = true
        end
    end
    if changed then dirty_cfg = true end
    FH_BAD = bad
end

---------------------------------------------------------------- JOURNAL
-- Журнал событий семьи (вступления, выходы, кики, ранги...). Хранится в Journal.json, максимум JMAX записей.
local journal = {}
local JMAX = 800
-- Чтение журнала с диска.
local function load_journal()
    local s = read_file(F_LOG)
    if not s or s == '' then return end
    local ok, t = pcall(decodeJson, s)
    if ok and type(t) == 'table' then journal = deep_conv(t, G) end
end
-- Запись журнала на диск.
local function save_journal()
    local ok, js = pcall(encodeJson, deep_conv(journal, U))
    if ok and js then write_file(F_LOG, js); dirty_log = false end
end
load_journal()
do   -- записи журнала со старой семьёй не показываем
    local keep = {}
    for _, e in ipairs(journal) do
        if not FH_BAD(e.m or '') and not FH_BAD(e.n or '') then keep[#keep + 1] = e end
    end
    if #keep ~= #journal then journal = keep; dirty_log = true end
end

-- kind: join, leave, kick, mute, rank, level, quest, bank, invite, other
-- Добавляет запись в начало журнала. kind: join, leave, kick, mute, rank, level, quest, bank, invite, other.
local function jadd(kind, nick, msg)
    table.insert(journal, 1, { t = os.time(), k = kind, n = nick or '', m = msg or '' })
    while #journal > JMAX do table.remove(journal) end
    dirty_log = true
end

---------------------------------------------------------------- PATTERNS (всё, что зависит от формата сообщений сервера)
-- PAT — все регулярные выражения (Lua-паттерны), зависящие от текста сервера.
-- Если Arizona поменяет формат сообщения, правится только эта таблица.
-- Патерны пишутся в UTF-8 и конвертируются в CP1251 через G() в конце таблицы.
local PAT = deep_conv({
    -- новости семьи: «[Альянс](Новости) Ник[ID]: действие»
    news_actor   = '^%[[^%]]-%(Новости%)%]%s*([%w_]+)%[(%d+)%]:%s*(.*)$',
    news_level   = '%[Новости Семьи%]%s*Член семьи:%s*([%w_]+)%[%d+%]%s*достиг%s*(%d+)%s*уровня',
    -- действия в тексте новости (после ника): банк, задания, вход/выход, кик, мут, ранги
    ev_bank_in   = '^[Пп]ополнил.-%$([%d%.,]+)',
    ev_bank_out1 = '^[Вв]зял%S*%s+%$([%d%.,]+)',
    ev_bank_out2 = '^[Сс]нял%S*%s+%$([%d%.,]+)',
    ev_talon     = '^обменял%s+(%d+)%s+талон',
    ev_quest     = '^выполнил.-ежедневное задание',
    ev_invite    = '^пригласил.-нового члена:%s*([%w_]+)',
    ev_join      = '^вступил',
    ev_leave     = '^самостоятельно покинул',
    ev_kick_off  = '^в оффлайне выгнал игрока%s+([%w_]+)',
    ev_kick      = '^выгнал игрока%s+([%w_]+)',
    ev_mute      = '^выдал бан семейного чата%s+([%w_]+)%[%d+%],%s*на%s+(%d+)%s*мин,%s*причина:%s*(.*)',
    ev_zam_set   = '^назначил%s+([%w_]+)%[%d+%]%s+заместителем',
    ev_zam_del   = '^снял%s+([%w_]+)%s+с поста заместителя',
    ev_rank      = '^установил ранг%s+(%d+)',
    ev_rank_to   = 'игроку%s+([%w_]+)',
    -- запасные (личные уведомления, без префикса новостей)
    -- запасные форматы (личные уведомления без префикса новостей)
    join_alt = {
        '([%w_]+) вступил%(а%) в вашу семью',
        '([%w_]+)%[%d+%] принят%(а%) в семью',
        'пригласил в семью нового члена:%s*([%w_]+)',
        '([%w_]+) принят%(а%) в семью',
    },
    level_alt = {
        '([%w_]+)%[?%d*%]? повысил%(а%) свой уровень до (%d+)',
        '([%w_]+)%[?%d*%]? повысил свой уровень до (%d+)',
        '([%w_]+)%[?%d*%]? получил%(а%) новый уровень[%s%-]*(%d*)',
    },
    quest_alt = {
        'Член семьи ([%w_]+)%s+выполнил ежедневное задание',
        '^([%w_]+)%s+выполнил%b()%s+ежедневное задание',
        '^([%w_]+)%s+выполнил семейный квест',
        '^([%w_]+)%s+сдал семейный квест',
    },
    coin_alt = {
        '([%w_]+) обменял (%d+) семейн',
        '([%w_]+) передал (%d+) семейн',
        '([%w_]+) сдал (%d+) семейн',
        '([%w_]+) внёс (%d+) монет в семейный',
    },
    -- ответы сервера на наши приглашения
    accept_info  = '^%[Информация%]%s*([%w_]+)%[%d+%]%s+принял%S*%s+ваше предложение',
    offer_ok     = 'Вы успешно предложили ([%w_]+)%[(%d+)%] вступить в вашу семью',
    refuse       = '^%[Информация%]%s*Игрок%s+([%w_]+)%s+отказался от вступления в семью',
    offer_sent   = '^%[Предложение%]%s*Вы успешно отправили предложение игроку%s+([%w_]+)',
    flood        = 'Не флуди',
    -- разбор строк чата: чат семьи и обычный чат («Ник[ID]: текст»)
    fam_chat     = '^%[[^%]]*Семь[^%]]*%]%s*([%w_]+)%[(%d+)%]%s*:%s*(.+)$',
    chat1        = '^%s*%(*%s*([%w_]+)%[(%d+)%]%s*:%s*(.+)$',
    chat2        = '^%s*([%w_]+)%[(%d+)%]%s+[^:%[%]]-:%s*(.+)$',
    -- фразы ошибки «игрок уже в семье / нельзя пригласить»
    invite_err   = { 'уже состоит в', 'уже является членом', 'уже в организации', 'уже в семье',
                     'является членом другой', 'не может быть приглашён', 'не может быть приглашен' },
    -- маркеры и кнопки диалога /fmembers
    dlg_online   = { '| Семья', 'В сети:' },
    dlg_offline  = 'ффлайн',
    next_page    = { 'Следующая', 'Вперед', 'Вперёд', '>>', '»' },
    prev_page    = { 'Предыдущая', '<<', '«' },
}, G)

---------------------------------------------------------------- RUNTIME STATE
-- RT — состояние времени выполнения (не сохраняется на диск).
-- Настройки лежат в cfg, а здесь всё, что живёт только пока скрипт запущен.
local RT = {
    -- включается командой /fhdbg
    debug = false,
    last_msgs = {},        -- для /fhdump
    invited = {},          -- id -> time
    -- состояние планировщика авто-пиара (см. tick_pr)
    pr = { pi = 1, last = {}, lastch = {}, next_t = 0, n = 0 },
    pos = {},              -- id -> {x,y,z,t}: позиции из onPlayerSync (запасной источник для «Рядом»)
    -- данные меню семьи (интерфейс 115): таблица, время получения, момент запроса, последний инвайт
    fam = nil, fam_t = 0, fam_wait = nil, inv_clock = nil,
    tries = {},            -- ник -> сколько раз приглашали (лимит cfg.invite.max_tries)
    -- ник -> время: игроки, которых сервер не даёт пригласить (в семье / в другой семье), TTL 30 мин
    blocked_nick = {},
    -- последний отправленный инвайт: {id, nick, t}
    last_invite = nil,
    last_auto_invite = 0,
    session_inv = 0,
    -- дедупликация событий (см. seen)
    seen_events = {},
    -- антиспам/модерация: счётчики по нику
    mute_stat = {},
    mute_times = {},
    nearby = {},
    -- mine: ник -> время (приглашённые лично мной); track: список инвайтов на экране; trk_ok/trk_no: счётчики за сессию
    mine = {}, joined = {}, track = {}, trk_ok = 0, trk_no = 0,
    -- выбранный игрок для меню действий
    sel = nil,
    me_nick = nil, me_id = nil, me_acc = nil,   -- ник/ID/№ аккаунта из /stats (запасной источник)
}
FH_RT = RT

-- Всплывающие уведомления в углу экрана (рисует интерфейс). kind: nil (акцент) | 'ok' | 'bad' | 'warn'.
RT.toasts = {}
function RT.toast(text, kind)
    local t = RT.toasts
    t[#t + 1] = { text = tostring(text), kind = kind, t = os.clock() }
    while #t > 4 do table.remove(t, 1) end
end

-- Возвращает true, если событие key уже обрабатывалось менее ttl секунд назад (по умолчанию 20).
-- Нужно, чтобы одно и то же сообщение сервера не вызывало действие дважды.
local function seen(key, ttl)
    local now = os.time()
    local t = RT.seen_events[key]
    if t and now - t < (ttl or 20) then return true end
    RT.seen_events[key] = now
    if math.random(1, 40) == 1 then
        for k, v in pairs(RT.seen_events) do if now - v > 120 then RT.seen_events[k] = nil end end
    end
    return false
end

local COL_MAIN = 0xFFFFA500
-- Вывод в чат клиента: say — строка в CP1251, sayu — строка в UTF-8 из исходника, dbg — только при /fhdbg.
local function say(s)    sampAddChatMessage(G('{FFA500}[FH] {FFFFFF}') .. s, 0xFFFFFFFF) end
local function sayu(s)   say(G(s)) end
local function dbg(s)    if RT.debug then sampAddChatMessage(G('{66CCFF}[FH debug] {FFFFFF}') .. tostring(s), 0xFFFFFFFF) end end

---------------------------------------------------------------- PLAYER HELPERS
-- ID на сервере: сначала штатным способом (как в оригинальном хелпере), иначе запасное значение из RT.
local function my_id()
    -- как в оригинальном хелпере: сначала штатный способ, /stats только как запасной
    local ok, res, id = pcall(sampGetPlayerIdByCharHandle, PLAYER_PED)
    if ok and res and id and id >= 0 and id < 1004 then return id end
    return RT.me_id or -1
end
-- Ник игрока: по ID из игры, иначе из RT.me_nick (/stats), иначе из настроек.
local function my_nick()
    local id = my_id()
    if id >= 0 then
        local ok, n = pcall(sampGetPlayerNickname, id)
        if ok and n and n ~= '' then return n end
    end
    if RT.me_nick and RT.me_nick ~= '' then return RT.me_nick end
    return cfg.me.nick or ''
end
-- ID -> ник; пустая строка, если игрока нет на сервере.
local function nick_of(id)
    id = tonumber(id)
    if id and id >= 0 and id < 1004 and (sampIsPlayerConnected(id) or id == my_id()) then
        return sampGetPlayerNickname(id) or ''
    end
    return ''
end
-- ник -> ID; nil, если игрока нет онлайн.
local function id_of(nick)
    if not nick or nick == '' then return nil end
    for i = 0, 1003 do
        if sampIsPlayerConnected(i) and sampGetPlayerNickname(i) == nick then return i end
    end
    return nil
end
-- Проверяет аргумент команды: число 0..1003 и игрок подключён. Возвращает ID или nil.
local function valid_id(a)
    a = tonumber(a)
    return a and a >= 0 and a <= 1003 and (a == my_id() or sampIsPlayerConnected(a)) and a or nil
end

-- fm — данные диалога /fmembers: онлайн и оффлайн списки с рангами, служебные поля постраничного чтения.
local fm = {                       -- данные /fmembers
    online = {}, online_n = 0, updated = 0,
    offline = {}, off_updated = 0,
    req = 0, kind = nil, pages = 0, prev = nil, cool = 0,
}
-- true, если ник есть в списке онлайн семьи или содержит наш тег.
local function in_family(nick)
    if fm.online[nick] then return true end
    local tag = cfg.me.tag or ''
    return tag ~= '' and nick:find(tag, 1, true) ~= nil
end
-- Ищет ник в чёрном списке (без учёта регистра). Возвращает запись и её индекс.
local function bl_find(nick)
    local ln = lower1251(nick or '')
    for i, b in ipairs(cfg.blacklist) do
        if lower1251(b.name or '') == ln then return b, i end
    end
end
-- Ранг участника из последнего /fmembers (nil, если неизвестен).
local function rank_of(nick)
    local e = fm.online[nick]
    return e and e.rank or nil
end

---------------------------------------------------------------- ТРЕКЕР ПРИГЛАШЕНИЙ (статус виден на экране, даже если чат летит)
-- st: wait (ждём ответ) | ok (вступил) | no (отказ) | exp (не ответил) | err (нельзя пригласить)
-- Ищет запись трекера по нику.
local function track_find(nick)
    for i, e in ipairs(RT.track) do if e.nick == nick then return e, i end end
end
-- Создаёт запись «ждём ответ» при отправке инвайта; повтор в течение 5 с считается тем же приглашением.
local function track_sent(nick, id)
    local old = track_find(nick)
    if old and old.st == 'wait' and os.time() - old.t < 5 then return old end   -- дубль того же приглашения
    local e = { nick = nick, id = id, t = os.time(), st = 'wait', n = (old and old.n or 0) + 1 }
    table.insert(RT.track, 1, e)
    while #RT.track > 40 do table.remove(RT.track) end
    return e
end
-- Меняет статус записи (ok/no/err); create — создать, если записи нет; foreign — приглашал не я.
local function track_set(nick, st, create, foreign)
    local e = track_find(nick)
    if not e then
        if not create then return end
        e = { nick = nick, t = os.time(), st = 'wait', n = 1, foreign = foreign }
        table.insert(RT.track, 1, e)
    end
    if e.st == 'wait' or e.st == 'exp' then
        e.st = st; e.t2 = os.time()
        if st == 'ok' then RT.trk_ok = RT.trk_ok + 1 elseif st == 'no' then RT.trk_no = RT.trk_no + 1 end
    end
end
-- Раз в цикл: истёкшие ожидания (>62 с) переводит в exp и чистит устаревшие блокировки ников.
local function track_tick()
    local now = os.time()
    for n, t in pairs(RT.blocked_nick) do if type(t) == 'number' and now - t > 1800 then RT.blocked_nick[n] = nil end end
    for _, e in ipairs(RT.track) do
        if e.st == 'wait' and now - e.t > 62 then e.st = 'exp'; e.t2 = now end
    end
end
-- Возвращает числа записей: ждём, вступили, отказ, не ответили.
local function track_counts()
    local w, ok, no, ex = 0, 0, 0, 0
    for _, e in ipairs(RT.track) do
        if e.st == 'wait' then w = w + 1 elseif e.st == 'ok' then ok = ok + 1
        elseif e.st == 'no' then no = no + 1 elseif e.st == 'exp' then ex = ex + 1 end
    end
    return w, ok, no, ex
end

-- Игроки в радиусе radius метров, отсортированные по расстоянию: {id, nick, dist}.
-- Два источника: персонажи в зоне стрима и позиции из пакетов синхронизации (RT.pos, TTL 8 с).
local function nearby_players(radius)
    local res = {}
    local me = my_id()
    local ok, mx, my, mz = pcall(getCharCoordinates, PLAYER_PED)
    if not ok then return res end
    local seen = {}
    local okc, chars = pcall(getAllChars)
    if not okc or type(chars) ~= 'table' then chars = {} end
    for _, h in pairs(chars) do
        if h ~= PLAYER_PED and doesCharExist(h) then
            local okp, found, id = pcall(sampGetPlayerIdByCharHandle, h)
            if okp and found and id and id ~= me and id >= 0 and sampIsPlayerConnected(id) then
                local x, y, z = getCharCoordinates(h)
                local d = getDistanceBetweenCoords3d(mx, my, mz, x, y, z)
                if d <= radius then res[#res + 1] = { id = id, nick = sampGetPlayerNickname(id) or '', dist = d }; seen[id] = true end
            end
        end
    end
    -- второй источник: позиции из пакетов синхронизации (не пропускает игроков без char-handle)
    local now = os.time()
    for id, ps in pairs(RT.pos) do
        if now - ps.t > 8 then RT.pos[id] = nil
        elseif not seen[id] and id ~= me and sampIsPlayerConnected(id) then
            local d = getDistanceBetweenCoords3d(mx, my, mz, ps.x, ps.y, ps.z)
            if d <= radius then res[#res + 1] = { id = id, nick = sampGetPlayerNickname(id) or '', dist = d } end
        end
    end
    table.sort(res, function(a, b) return a.dist < b.dist end)
    return res
end

---------------------------------------------------------------- PLACEHOLDERS
-- Подставляет плейсхолдеры в текст: {get_ru_nick}, {arg_id}, {my_name}, {my_rank}, {family_name},
-- {family_tag}, {my_id}, {my_nick}, {g:муж|жен}, {get_time}, {get_date} и поля из extra.
local function fill(text, target_id, extra)
    text = tostring(text or '')
    extra = extra or {}
    if target_id then
        local nick = nick_of(target_id)
        text = text:gsub('{get_ru_nick}', function() return ru_nick(nick) end)
        text = text:gsub('{get_ru_name}', function() return ru_nick(nick, true) end)
        text = text:gsub('{get_rp_nick}', function() return (nick:gsub('_', ' ')) end)
        text = text:gsub('{get_nick}', function() return nick end)
        text = text:gsub('{arg_id}', tostring(target_id))
    end
    for k, v in pairs(extra) do
        text = text:gsub('{' .. k .. '}', function() return tostring(v) end)
    end
    local mn = cfg.me.name ~= '' and cfg.me.name or ru_nick(my_nick())
    local rn = tonumber(cfg.me.rank) or 1
    text = text:gsub('{my_name}', function() return mn end)
    text = text:gsub('{my_rank}', function() return cfg.ranks[rn] or '' end)
    text = text:gsub('{family_name}', function() return cfg.me.family end)
    text = text:gsub('{family_tag}', function() return cfg.me.tag end)
    text = text:gsub('{my_id}', function() return tostring(my_id()) end)
    text = text:gsub('{my_nick}', function() return my_nick() end)
    text = text:gsub('{g:([^|}]*)|([^}]*)}', function(m, f) return cfg.me.female and f or m end)
    text = text:gsub('{get_time}', function() return os.date('%H:%M:%S') end)
    text = text:gsub('{get_date}', function() return os.date('%d.%m.%Y') end)
    return text
end

---------------------------------------------------------------- OUTBOX (единая очередь исходящих сообщений)
-- Очередь исходящих сообщений. Всё, что скрипт отправляет в чат, идёт только через неё —
-- так соблюдается пауза против «Не флуди». Qgen меняется при q_stop и отменяет уже запланированное.
local Q, Qgen, Qsending, Qlast = {}, 0, false, 0
local MIN_GAP = 1.0
local Qgap, Qhold, Qlast_it = MIN_GAP, 0, nil

-- Добавляет строку в очередь; delay — пауза перед отправкой (сек).
local function q_push(s, delay) Q[#Q + 1] = { s = s, d = delay or 0 } end
-- Добавляет в очередь только паузу.
local function q_wait(sec) Q[#Q + 1] = { d = sec or 0 } end
-- Разбивает многострочный текст на строки и ставит каждую в очередь (с подстановкой плейсхолдеров).
local function q_lines(text, delay, target_id, extra, prefix)
    local first = true
    for _, line in ipairs(split_lines(text)) do
        q_push((prefix or '') .. fill(line, target_id, extra), first and 0 or (delay or 1.5))
        first = false
    end
end
-- Сбрасывает очередь (кнопка СТОП и /stop).
local function q_stop() Q = {}; Qgen = Qgen + 1 end
-- true, пока в очереди есть строки или идёт отправка.
local function q_busy() return #Q > 0 or Qsending end

-- сервер ответил «Не флуди!»: ждём, делаем паузы между сообщениями длиннее и повторяем последнюю строку
-- Вызывается при ответе сервера «Не флуди»: пауза 2.5 с, увеличение зазора и до 2 повторов последней строки.
local function q_flood()
    Qhold = os.clock() + 2.5
    Qgap = math.min(2.2, Qgap + 0.3)
    local it = Qlast_it
    if it and it.gen == Qgen and os.clock() - Qlast < 3 and (it.retry or 0) < 2 then
        table.insert(Q, 1, { s = it.s, d = 0, retry = (it.retry or 0) + 1 })
        Qlast_it = nil
    end
end

-- Фоновый поток очереди: берёт строку, ждёт её delay и общий зазор, отправляет через sampSendChat
-- и вызывает RT.on_sent (хук для трекера инвайтов).
local function q_worker()
    local calm = os.clock()
    while true do
        wait(40)
        if Qgap > MIN_GAP and os.clock() - Qlast > 25 then Qgap = MIN_GAP end   -- спокойно — возвращаем скорость
        local it = Q[1]
        if it then
            table.remove(Q, 1)
            Qsending = true
            local gen = Qgen
            pcall(function()
                if (it.d or 0) > 0 then wait(it.d * 1000) end
                while os.clock() < Qhold and gen == Qgen do wait(100) end
                if gen == Qgen and it.s and it.s ~= '' then
                    local gap = os.clock() - Qlast
                    if gap < Qgap then wait((Qgap - gap) * 1000) end
                    if gen == Qgen then
                        sampSendChat(it.s); Qlast = os.clock()
                        Qlast_it = { s = it.s, gen = gen, retry = it.retry }
                        if RT.on_sent then pcall(RT.on_sent, it.s) end
                    end
                end
            end)
            Qsending = false
        end
    end
end

-- удобные обёртки
-- Короткое имя для q_lines (совместимость со старыми вызовами).
local function send_template(text, delay, target_id, extra) q_lines(text, delay, target_id, extra) end

-- Берёт следующий вариант из секции настроек (welcome/level/quest) по кругу.
local function pick_variant(sec)
    local v = sec.v or {}
    if #v == 0 then return nil end
    local idx = ((sec.idx or 0) % #v) + 1
    sec.idx = idx; mark()
    return v[idx]
end
-- Ставит в очередь текст следующего варианта для игрока nick (с префиксом /fam, если sec.fam).
local function say_variant(sec, nick, extra)
    local v = pick_variant(sec)
    if not v then return end
    local ex = { player_name = ru_nick(nick, true), nick = nick }
    for k, val in pairs(extra or {}) do ex[k] = val end
    q_lines(v.t, v.d or 1.5, nil, ex, sec.fam and G('/fam ') or '')
end

-- Часто используемые куски текста сервера (CP1251): метки новостей семьи и слова для поиска в заголовках диалогов.
local S_NEWS, S_NEWS2, S_EM, S_UCH = G('(Новости)'), G('Новости Семьи'), G('емь'), G('астник')

---------------------------------------------------------------- LEDGER (учёт для выплат)
-- Ключ текущей недели (дата понедельника) — для сброса недельного счётчика.
local function week_key()
    local t = os.time()
    local wd = tonumber(os.date('%w', t)) or 0
    return os.date('%Y%m%d', t - ((wd + 6) % 7) * 86400)
end
-- Запись статистики участника cfg.ledger[nick]; создаётся при первом обращении.
-- Поля: inv/quest/talon/coin — всего; day/week/month — за период; u_* — дублирующие счётчики, оставлены для совместимости со старыми настройками.
local function L(nick)
    local e = cfg.ledger[nick]
    if not e then
        e = { inv = 0, quest = 0, talon = 0, coin = 0, u_inv = 0, u_quest = 0, u_talon = 0, u_coin = 0,
              day = 0, week = 0, month = 0 }
        cfg.ledger[nick] = e
    end
    return e
end
-- Обнуляет дневной/недельный/месячный счётчики записи, если период сменился.
local function L_roll(e)
    local dk, wk, mk = os.date('%d.%m.%Y'), week_key(), os.date('%m.%Y')
    if e.dk ~= dk then e.day = 0; e.dk = dk end
    if e.wk ~= wk then e.week = 0; e.wk = wk end
    if e.mk ~= mk then e.month = 0; e.mk = mk end
end
-- Засчитывает приглашение пригласившему (не чаще раза в 30 с на одного нового игрока).
local function count_invite(inviter, newnick)
    if seen('inv:' .. tostring(newnick), 30) then return end
    local e = L(inviter)
    L_roll(e)
    e.inv = e.inv + 1; e.u_inv = e.u_inv + 1
    e.day = e.day + 1; e.week = e.week + 1; e.month = e.month + 1
    if inviter == my_nick() then RT.session_inv = RT.session_inv + 1 end
    mark()
end

---------------------------------------------------------------- ACTIONS (команды управления семьёй)
-- A — действия над игроками. Каждое просто ставит нужные команды в очередь q_push.
local A = {}

-- Единая «бухгалтерия» одного приглашения: запоминает последний инвайт, счётчик попыток,
-- время для окна ошибок и ставит запись в трекер. Вызывается перед отправкой /faminvite.
local function note_invite(id, nick)
    RT.last_invite = { id = id, nick = nick, t = os.time() }
    RT.invited[id] = os.time()
    RT.tries[nick] = (RT.tries[nick] or 0) + 1
    RT.inv_clock = os.clock()
    track_sent(nick, id)
end

-- Быстрый инвайт: /faminvite id (с проверкой чёрного списка).
function A.invite_quick(id)
    local nick = nick_of(id)
    if nick == '' then sayu('Игрок не найден.'); return end
    local b = bl_find(nick)
    if b then say(G('{FF6666}Игрок ') .. nick .. G(' в чёрном списке: ') .. (b.reason or '')); return end
    note_invite(id, nick)
    q_push('/faminvite ' .. id)
end
-- Инвайт с РП-отыгровкой (текст cfg.invite.rp, строки в очередь).
function A.invite_rp(id)
    local nick = nick_of(id)
    if nick == '' then sayu('Игрок не найден.'); return end
    local b = bl_find(nick)
    if b then say(G('{FF6666}Игрок ') .. nick .. G(' в чёрном списке: ') .. (b.reason or '')); return end
    note_invite(id, nick)
    q_lines(cfg.invite.rp, cfg.invite.rp_delay, id)
end
-- Кик: /famuninvite по ID, если игрок онлайн, иначе /famoffkick по нику.
function A.kick(nick, reason)
    local id = id_of(nick)
    if id then q_push(('/famuninvite %d %s'):format(id, reason or ''))
    else q_push('/famoffkick ' .. nick) end
end
-- Мут семейного чата: /fammute.
function A.mute(nick, minutes, reason)
    local id = id_of(nick)
    q_push(('/fammute %s %d %s'):format(id and tostring(id) or nick, tonumber(minutes) or 30, reason or ''))
end
-- Размут: /famunmute.
function A.unmute(nick)
    local id = id_of(nick)
    q_push('/famunmute ' .. (id and tostring(id) or nick))
end
-- Выговор: /famwarn (нужен ID, игрок онлайн).
function A.warn(nick, reason)
    local id = id_of(nick)
    if not id then sayu('Выговор можно выдать только игроку онлайн (нужен ID).'); return end
    q_push(('/famwarn %d %s'):format(id, reason or ''))
end
-- Снять выговор: /unfamwarn.
function A.unwarn(nick)
    local id = id_of(nick)
    if not id then sayu('Нужен игрок онлайн (ID).'); return end
    q_push('/unfamwarn ' .. id)
end
-- Смена ранга /setfrank (1..10); при включённом авто-теге ставит тег по названию ранга.
function A.set_rank(nick, rank)
    local id = id_of(nick)
    if not id then sayu('Ранг можно менять только игроку онлайн (нужен ID).'); return end
    rank = math.max(1, math.min(10, tonumber(rank) or 1))
    q_push(('/setfrank %d %d'):format(id, rank))
    if cfg.auto_tag and (cfg.ranks[rank] or '') ~= '' then
        q_push('/famtag ' .. nick .. ' ' .. cfg.ranks[rank], 0.8)
    end
    if fm.online[nick] then fm.online[nick].rank = rank end
end
-- Похвала /praise.
function A.praise(nick) q_push('/praise ' .. nick) end
-- Выдать тег /famtag.
function A.tag(nick, tag) if nick ~= '' and (tag or '') ~= '' then q_push('/famtag ' .. nick .. ' ' .. tag) end end
-- Снять тег /famuntag.
function A.untag(id) q_push('/famuntag ' .. id) end
-- Назначить (on=true) или снять заместителя.
function A.zam(id, on) q_push((on and '/famaddzam ' or '/famdelzam ') .. id) end
-- Добавить игрока в чёрный список скрипта.
function A.bl_add(nick, reason)
    if nick == '' then return end
    if bl_find(nick) then sayu('Уже в чёрном списке.'); return end
    table.insert(cfg.blacklist, { name = nick, reason = reason or '', date = os.date('%d.%m.%Y') })
    mark(); say(nick .. G(' добавлен в чёрный список.'))
end
-- Спавн семейного транспорта: предупреждение в /fam, отсчёт delay секунд, /famspawn.
function A.spawn(delay)
    delay = tonumber(delay) or cfg.spawn_delay or 30
    q_push(G('/fam Внимание! Через ') .. delay .. G(' сек. произойдёт спавн семейного транспорта!'))
    q_wait(delay)
    q_push('/famspawn')
    q_push(G('/fam Семейный транспорт заспавнен!'), 0.5)
end

---------------------------------------------------------------- /fmembers + оффлайн-список
-- Разбивает текст диалога на строки без цветовых кодов (для style 5 пропускает заголовок таблицы).
local function split_items(text, style)
    local items, n = {}, 0
    for line in (text .. '\n'):gmatch('(.-)\n') do
        n = n + 1
        if not (n == 1 and style == 5) then items[#items + 1] = strip(line):gsub('\r', '') end
    end
    while #items > 0 and trim(items[#items]) == '' do items[#items] = nil end
    return items
end
-- true, если строка s содержит любую подстроку из list.
local function has_any(s, list)
    for _, p in ipairs(list) do if s:find(p, 1, true) then return true end end
    return false
end
-- Индекс (с 0, как в диалоге) первой строки, содержащей элемент list — например кнопки «Следующая».
local function find_row(items, list)
    for i, row in ipairs(items) do if has_any(row, list) then return i - 1 end end
end

-- Запрашивает список онлайн-участников (/fmembers) не чаще раза в 3 с.
local function fm_request()
    if os.clock() < fm.cool then return end
    fm.cool = os.clock() + 3
    fm.req = os.clock() + 15 + #Q * 3
    q_push('/fmembers')
end

-- Завершает чтение диалога: сохраняет собранный список в fm.online / fm.offline и закрывает диалог.
local function fm_finish(kind, dialog_id, title)
    if kind == 'online' then
        fm.online = fm.tmp or {}
        local c = 0
        for _ in pairs(fm.online) do c = c + 1 end
        fm.online_n = tonumber(title:match(G('В сети:%s*(%d+)'))) or c
        fm.updated = os.time()
        local fname = trim(title:match('^(.-)%s*%(') or '')
        if fname ~= '' and cfg.me.family == '' then cfg.me.family = fname; mark() end
        local mine = fm.online[my_nick()]
        if mine and mine.rank then cfg.me.rank = mine.rank; mark() end
        say(G('Онлайн обновлён: ') .. c .. G(' чел.'))
    else
        fm.offline = fm.tmp or {}
        fm.off_updated = os.time()
        local c = 0
        for _ in pairs(fm.offline) do c = c + 1 end
        say(G('Оффлайн-список обновлён: ') .. c .. G(' чел.'))
    end
    fm.kind, fm.tmp, fm.prev, fm.pages = nil, nil, nil, 0
    fm.req = 0
    lua_thread.create(function() wait(120); sampSendDialogResponse(dialog_id, 0, 0, '') end)
end

-- Разбор диалога /fmembers (онлайн и оффлайн): читает страницы подряд, нажимая «Следующая»,
-- до повтора страницы (защита от зацикливания — не более 40 страниц).
-- возвращает true, если диалог обработан скриптом (и его надо скрыть)
local function fm_dialog(id, style, title, text)
    local t = strip(title or '')
    local kind
    if fm.kind and (id == fm.dlg or (fm.kind == 'online' and has_any(t, PAT.dlg_online))
                    or (fm.kind == 'offline' and t:find(PAT.dlg_offline, 1, true))) then
        kind = fm.kind
    elseif fm.req > os.clock() and has_any(t, PAT.dlg_online) then
        kind = 'online'
    elseif t:find(PAT.dlg_offline, 1, true) and (t:find(S_EM, 1, true) or t:find(S_UCH, 1, true)) then
        kind = 'offline'
    end
    if not kind then return false end

    if fm.kind ~= kind then fm.kind, fm.tmp, fm.pages, fm.prev = kind, {}, 0, nil end
    fm.dlg = id
    local items = split_items(text or '', style)
    local sig = table.concat(items, '|')
    fm.pages = fm.pages + 1

    for _, row in ipairs(items) do
        if kind == 'online' then
            local rank = row:match('^%s*%((%d+)%)') or row:match('[%w_]%(%d+%)%s*[^%(%)]+%((%d+)%)')
            local nick, pid = row:match('([%a][%w]*_[%w_]+)%((%d+)%)')
            nick = nick or row:match('([%a][%w]*_[%w_]+)')
            if nick then
                fm.tmp[nick] = { rank = tonumber(rank), id = tonumber(pid), lvl = tonumber(row:match('%)%s*%[(%d+)%]')) }
            end
        else
            local nick = row:match('([%a][%w]*_[%w_]+)')
            if nick then
                local days = row:match(G('Дней:%s*(%d+)')) or row:match(G('не в сети%s*(%d+)')) or row:match(G('(%d+)%s*дн'))
                fm.tmp[nick] = tonumber(days) or 0
            end
        end
    end

    local nxt = find_row(items, PAT.next_page)
    if nxt and sig ~= fm.prev and fm.pages < 40 then
        fm.prev = sig
        lua_thread.create(function() wait(150); sampSendDialogResponse(id, 1, nxt, '') end)
    else
        fm_finish(kind, id, t)
    end
    return true
end

---------------------------------------------------------------- MODERATION
-- Словари для автомодерации: подстроки, начала слов и точные слова (в CP1251, в нижнем регистре).
local BAD_SUB = deep_conv({ 'хуй','пизд','бляд','блят','пидор','пидар','пидр','залуп','гандон','мудак','мудил','еблан','ебуч','ебал','ёбан','хуев','хуяч' }, G)
local BAD_PRE = deep_conv({ 'ебан','ебат','ебну','ебыр','хуе','хуя','хуё','шлюх','сучк','сучар','мраз','выродк','ублюд','педик','уебищ','уебан' }, G)
local BAD_EXACT = {}
for _, w in ipairs({ 'лох','лохи','лошара','чмо','дебил','идиот','кретин','даун','тупой','тупая','тупые','урод','уроды','сука','суки','гнида','падла','тварь' }) do
    BAD_EXACT[G(w)] = true
end
-- true, если сообщение содержит слово из словарей.
local function has_insult(msg)
    for _, w in ipairs(words(msg)) do
        if BAD_EXACT[w] then return true end
        for _, p in ipairs(BAD_SUB) do if w:find(p, 1, true) then return true end end
        for _, p in ipairs(BAD_PRE) do if w:sub(1, #p) == p then return true end end
    end
    return false
end

-- Лимит автомутов в минуту (cfg.mod.max_per_min).
local function mute_allowed()
    local now = os.time()
    local t = RT.mute_times
    while #t > 0 and now - t[1] > 60 do table.remove(t, 1) end
    return #t < (cfg.mod.max_per_min or 3)
end

-- Автомодерация чата семьи: оскорбления, спам (3 одинаковых за 90 с), флуд.
-- Равных и старших по рангу не трогает; в режиме notify_only только предупреждает в чат.
local function moderate(nick, id, msg)
    if nick == my_nick() then return end
    local r = rank_of(nick)
    if r and r >= (tonumber(cfg.me.rank) or 1) then return end   -- не трогаем равных и старших
    local st = RT.mute_stat[nick]
    if not st then st = { last = 0, msgs = {}, stext = '', scount = 0, stime = 0 }; RT.mute_stat[nick] = st end
    local now = os.time()
    local reason, minutes

    if cfg.mod.insults and has_insult(msg) then
        reason, minutes = G('Авто-мут: оскорбления/мат'), cfg.mod.t_insults
    end
    if not reason and cfg.mod.spam then
        local norm = table.concat(words(msg), ' ')
        if norm ~= '' and st.stext == norm and now - st.stime < 90 then st.scount = st.scount + 1
        else st.stext, st.scount, st.stime = norm, 1, now end
        if st.scount >= 3 then st.scount = 0; reason, minutes = G('Авто-мут: спам'), cfg.mod.t_spam end
    end
    if not reason and cfg.mod.flood then
        table.insert(st.msgs, now)
        local i = 1
        while i <= #st.msgs do
            if now - st.msgs[i] > cfg.mod.flood_sec then table.remove(st.msgs, i) else i = i + 1 end
        end
        if #st.msgs >= cfg.mod.flood_n then st.msgs = {}; reason, minutes = G('Авто-мут: флуд'), cfg.mod.t_flood end
    end
    if not reason then return end
    if now - st.last < 300 then return end
    st.last = now
    if cfg.mod.notify_only then
        say(G('{FFAA55}') .. reason .. ': ' .. nick .. '[' .. id .. ']: ' .. msg)
        say(G('{AAAAAA}Режим «только уведомлять». Мут: /fammute ') .. id .. ' ' .. minutes .. ' ' .. reason)
        jadd('mute', nick, G('нарушение (') .. reason .. ')')
        return
    end
    if not mute_allowed() then dbg('лимит автомутов в минуту'); return end
    table.insert(RT.mute_times, now)
    q_push(('/fammute %s %d %s'):format(id, minutes, reason), 0.4)
    jadd('mute', nick, reason .. G(', ') .. minutes .. G(' мин'))
end

---------------------------------------------------------------- EVENTS
-- Предупреждает, если вступил игрок из чёрного списка (и пишет об этом в /fam при cfg.bl_fam).
local function check_blacklist_join(nick)
    local b = bl_find(nick)
    if not b then return end
    say(G('{FF4444}ВНИМАНИЕ! ') .. nick .. G(' в чёрном списке: ') .. (b.reason or ''))
    if cfg.bl_fam then
        q_push(G('/fam [ЧС] Игрок ') .. nick .. G(' находится в чёрном списке: ') .. ((b.reason ~= '' and b.reason) or G('без причины')), 1.0)
    end
end

-- true, если приглашение этого игрока отправил я (метка, трекер или последний инвайт в пределах нескольких минут).
local function is_mine(nick)
    local t = RT.mine[nick]
    if t and os.time() - t < 600 then return true end
    local e = track_find(nick)
    if e and not e.foreign and os.time() - e.t < 600 then return true end
    return RT.last_invite ~= nil and RT.last_invite.nick == nick and os.time() - RT.last_invite.t < 300
end
-- Помечает игрока как приглашённого мной.
local function mark_mine(nick) RT.mine[nick] = os.time() end

-- РП-отыгровка времени после принятия МОЕГО приглашения (у каждого зама своя, по его нику)
-- РП-отыгровка /time после принятия моего приглашения (раз в минуту на игрока).
local function time_rp(nick)
    if not cfg.invite.time_on or (cfg.invite.time_text or '') == '' then return end
    if seen('tm:' .. nick, 60) then return end
    q_lines(cfg.invite.time_text, 1.5, nil)
end

-- Запись «вступил» в журнал + проверка чёрного списка.
local function on_join_log(nick)
    RT.joined[nick] = os.time()
    if seen('jl:' .. nick, 60) then return end
    jadd('join', nick, G('вступил в семью'))
    check_blacklist_join(nick)
end
-- Приветствие нового участника (через 1.5 с). С only_mine — только тем, кого пригласил я.
local function welcome_for(nick)
    if not cfg.welcome.on then return end
    if cfg.welcome.only_mine and not is_mine(nick) then return end
    if seen('wl:' .. nick, 60) then return end
    if #Q > 10 then return end   -- очередь забита: не копим приветствия
    lua_thread.create(function() wait(1500); say_variant(cfg.welcome, nick) end)
end
-- Игрок вступил в семью (по новостям).
local function on_join(nick, actor)
    track_set(nick, 'ok')
    on_join_log(nick)
    welcome_for(nick)
end

-- Игрок принял МОЁ приглашение (личное уведомление).
local function on_accept(nick)
    mark_mine(nick)
    track_set(nick, 'ok', true, false)
    time_rp(nick)
    on_join_log(nick)
    welcome_for(nick)
end

-- Повышение уровня: пишет в журнал и копит ники в пачку RT.batch для поздравления.
local function on_level(nick, lvl)
    if seen('lvl:' .. nick .. tostring(lvl), 30) then return end
    jadd('level', nick, G('достиг ') .. tostring(lvl or '?') .. G(' уровня'))
    if cfg.level.on then
        RT.batch = RT.batch or {}
        for _, n in ipairs(RT.batch) do if n == nick then return end end
        table.insert(RT.batch, nick)
        RT.batch_t = RT.batch_t or os.time()
    end
end

-- Выполнено задание: счётчик, журнал, благодарность.
local function on_quest(nick)
    if seen('quest:' .. nick, 8) then return end
    local e = L(nick); e.quest = e.quest + 1; e.u_quest = e.u_quest + 1; mark()
    jadd('quest', nick, G('выполнил ежедневное задание'))
    if cfg.quest.on then say_variant(cfg.quest, nick) end
end

-- Раз в цикл: если окно cfg.level.window прошло — поздравляет по одному (<3 человек) или общим сообщением.
local function flush_batch()
    if not RT.batch_t or os.time() - RT.batch_t < (cfg.level.window or 3) then return end
    local batch = RT.batch or {}
    RT.batch, RT.batch_t = {}, nil
    if #batch == 0 then return end
    if #batch < 3 then
        for _, nick in ipairs(batch) do say_variant(cfg.level, nick) end
    else
        local names = {}
        for _, n in ipairs(batch) do names[#names + 1] = ru_nick(n, true) end
        local many = split_lines(cfg.level.many)
        if #many == 0 then return end
        cfg.level.midx = ((cfg.level.midx or 0) % #many) + 1
        q_push((cfg.level.fam and G('/fam ') or '') .. (many[cfg.level.midx]:gsub('{names}', function() return table.concat(names, ', ') end)), 1.5)
    end
end

-- Разбор тела новости семьи по PAT.ev_*: банк, талоны, задания, приглашения, вход/выход, кик, мут, ранги.
-- Возвращает true, если событие распознано.
local function on_news(actor, aid, body)
    local m
    m = body:match(PAT.ev_bank_in)
    if m then
        local sum = num_from(m)
        jadd('bank', actor, G('пополнил склад на $') .. money(sum))
        return true
    end
    m = body:match(PAT.ev_bank_out1) or body:match(PAT.ev_bank_out2)
    if m then
        local sum = num_from(m)
        jadd('bank', actor, G('взял со склада $') .. money(sum))
        if (cfg.bank_alert or 0) > 0 and sum >= cfg.bank_alert then
            say(G('{FF6666}Склад: ') .. actor .. G(' взял $') .. money(sum))
            printStyledString(G('~r~Sklad: ~w~') .. actor .. ' $' .. money(sum), 4000, 6)
        end
        return true
    end
    m = body:match(PAT.ev_talon)
    if m then
        local n = tonumber(m) or 0
        local e = L(actor); e.talon = e.talon + n; e.u_talon = e.u_talon + n; mark()
        jadd('other', actor, G('обменял талонов: ') .. n)
        return true
    end
    if body:find(PAT.ev_quest) then on_quest(actor); return true end
    m = body:match(PAT.ev_invite)
    if m then
        count_invite(actor, m)
        jadd('invite', actor, G('пригласил ') .. m)
        if actor == my_nick() and my_nick() ~= '' then on_accept(m) end
        return true
    end
    if body:find(PAT.ev_join) then on_join(actor); return true end
    if body:find(PAT.ev_leave) then jadd('leave', actor, G('покинул семью')); return true end
    m = body:match(PAT.ev_kick_off)
    if m then jadd('kick', actor, G('в оффлайне выгнал ') .. m); return true end
    m = body:match(PAT.ev_kick)
    if m then jadd('kick', actor, G('выгнал ') .. m); return true end
    local mt, mm, mr = body:match(PAT.ev_mute)
    if mt then jadd('mute', actor, G('мут ') .. mt .. G(' на ') .. mm .. G(' мин: ') .. mr); return true end
    m = body:match(PAT.ev_zam_set)
    if m then jadd('rank', actor, m .. G(' назначен заместителем')); return true end
    m = body:match(PAT.ev_zam_del)
    if m then jadd('rank', actor, m .. G(' снят с поста заместителя')); return true end
    m = body:match(PAT.ev_rank)
    if m then
        local who = body:match(PAT.ev_rank_to)
        jadd('rank', actor, G('ранг ') .. m .. G(' -> ') .. (who or '?'))
        return true
    end
    jadd('other', actor, body)
    return false
end

-- Пробует паттерны из list по очереди и возвращает захваты первого совпавшего.
local function match_first(list, s)
    for _, p in ipairs(list) do
        local a, b = s:match(p)
        if a then return a, b end
    end
end

---------------------------------------------------------------- KEYWORD INVITE
-- Разбор строки обычного чата: ник, ID, текст.
local function parse_chat(ct)
    local n, i, m = ct:match(PAT.chat1)
    if not n then n, i, m = ct:match(PAT.chat2) end
    return n, tonumber(i), m
end
-- Ищет фразу целыми словами (без учёта регистра и пунктуации).
local function has_phrase(msg, phrase)
    local mw, pw = words(msg), words(phrase)
    if #pw == 0 or #mw < #pw then return false end
    for s = 1, #mw - #pw + 1 do
        local ok = true
        for k = 1, #pw do if mw[s + k - 1] ~= pw[k] then ok = false; break end end
        if ok then return true end
    end
    return false
end
-- Авто-инвайт по ключевой фразе в чате (cfg.invite.kw). Защиты: ник должен совпадать с ID,
-- не повторять чаще repeat_sec, пропускать чёрный список, вступивших и исчерпавших лимит попыток.
local function keyword_invite(nick, id, msg)
    if not cfg.invite.kw_on or id == my_id() or nick == my_nick() then return end
    if not sampIsPlayerConnected(id) or sampGetPlayerNickname(id) ~= nick then return end   -- id из текста должен совпадать с ником
    if RT.invited[id] and os.time() - RT.invited[id] < (tonumber(cfg.invite.repeat_sec) or 60) + 1 then return end
    if RT.blocked_nick[nick] or RT.joined[nick] or in_family(nick) or bl_find(nick) or not RT.can_try(nick) then return end
    if os.time() - RT.last_auto_invite < 3 then return end
    for _, kw in ipairs(cfg.invite.kw) do
        if kw ~= '' and has_phrase(msg, kw) then
            RT.last_auto_invite = os.time()
            note_invite(id, nick)
            q_push('/faminvite ' .. id, 0.4)
            jadd('invite', nick, G('авто-инвайт по ключевому слову'))
            return
        end
    end
end

-- true, пока на игрока не исчерпан лимит приглашений cfg.invite.max_tries.
function RT.can_try(nick)
    return (RT.tries[nick] or 0) < (tonumber(cfg.invite.max_tries) or 3)
end
-- Хук очереди: вызывается в момент реальной отправки строки (обновляет время инвайта и окно /fmembers).
RT.on_sent = function(s)       -- вызывается в момент реальной отправки строки из очереди
    if s:find('^/faminvite') and RT.last_invite then RT.last_invite.t = os.time() end
    if s == '/fmembers' then fm.req = os.clock() + 15 end
end

-- позиции игроков из синхронизации (кэш для «Рядом»)
do
    -- Кэш позиций игроков из пакетов синхронизации (второй источник для «Рядом»); прежний обработчик вызывается дальше.
    local prev = sampev.onPlayerSync
    function sampev.onPlayerSync(id, data)
        if data and data.position then
            RT.pos[id] = { x = data.position.x, y = data.position.y, z = data.position.z, t = os.time() }
        end
        if prev then return prev(id, data) end
    end
end

---------------------------------------------------------------- MAIN MESSAGE HANDLER
-- Главный разбор серверных сообщений (порядок важен):
-- 1) ошибки инвайта; 2) личные уведомления (принял / отказ); 3) новости семьи;
-- 4) запасные форматы уровней, вступлений, заданий, монет; 5) модерация и ключевые слова.
local function handle_message(color, text)
    local ct = strip(text)

    -- ошибки инвайта: привязываем к последнему приглашённому
    if RT.last_invite and os.time() - RT.last_invite.t < 10 and not (parse_chat(ct) ~= nil or ct:find('^%[' .. G('Информация') .. '%]') or ct:find('^%[' .. G('Предложение') .. '%]')) then
        local low = lower1251(ct)
        for _, p in ipairs(PAT.invite_err) do
            if low:find(lower1251(p), 1, true) then
                RT.blocked_nick[RT.last_invite.nick] = os.time()
                track_set(RT.last_invite.nick, 'err')
                dbg('invite blocked: ' .. RT.last_invite.nick)
                break
            end
        end
    end

    -- личные уведомления о МОЁМ приглашении (приходят только пригласившему)
    local acc = ct:match(PAT.accept_info)
    if acc then
        on_accept(acc)
        if not RT.last_invite or RT.last_invite.nick ~= acc then RT.last_invite = { id = id_of(acc), nick = acc, t = os.time() } end
        return
    end
    if ct:find('^%[' .. G('Ошибка') .. '%]%s*' .. PAT.flood) then q_flood() end
    local ok_n, ok_id = ct:match(PAT.offer_ok)
    if not ok_n then ok_n = ct:match(PAT.offer_sent) end
    if ok_n then
        mark_mine(ok_n)
        if ok_id then RT.invited[tonumber(ok_id)] = os.time() end
        local e0 = track_find(ok_n)
        if e0 and e0.st == 'wait' and os.time() - e0.t < 70 then e0.id = e0.id or tonumber(ok_id)   -- подтверждение уже учтённого приглашения
        else track_sent(ok_n, tonumber(ok_id)) end
    end
    local rf = ct:match(PAT.refuse)
    if rf then
        mark_mine(rf)
        track_set(rf, 'no', true, false)
        return
    end

    -- новости семьи
    if ct:find(S_NEWS, 1, true) or ct:find(S_NEWS2, 1, true) then
        local a, aid, body = ct:match(PAT.news_actor)
        if a then
            local known = on_news(a, aid, body)
            if not known and RT.debug then dbg(G('новость не распознана: ') .. ct) end
        else
            local ln, lv = ct:match(PAT.news_level)
            if ln then on_level(ln, lv)
            elseif RT.debug then dbg(G('формат новости не распознан: ') .. ct) end
        end
        table.insert(RT.last_msgs, 1, ct); if #RT.last_msgs > 40 then table.remove(RT.last_msgs) end
        return
    end

    -- уровень / вступление / квест / монеты из личных уведомлений
    local is_chat = (parse_chat(ct) ~= nil) or ct:find('^%[') ~= nil
    local n1, n2 = match_first(PAT.level_alt, ct)
    if n1 and not is_chat then on_level(n1, tonumber(n2)) end

    local jn = match_first(PAT.join_alt, ct)
    if jn and not is_chat then
        on_join(jn)
        if RT.last_invite and RT.last_invite.nick == jn and os.time() - RT.last_invite.t < 120 then
            count_invite(my_nick(), jn)
        end
    end

    local qn = match_first(PAT.quest_alt, ct)
    if qn and not is_chat then on_quest(qn) end

    for _, p in ipairs(PAT.coin_alt) do
        local cn, ca = ct:match(p)
        if cn and not is_chat then
            if not seen('coin:' .. cn .. ca, 10) then
                local e = L(cn); local k = tonumber(ca) or 1
                e.coin = e.coin + k; e.u_coin = e.u_coin + k; mark()
                jadd('other', cn, G('сдал семейных монет: ') .. k)
            end
            break
        end
    end

    -- чат семьи -> модерация
    if (cfg.mod.insults or cfg.mod.spam or cfg.mod.flood) then
        local nick, id, msg = ct:match(PAT.fam_chat)
        if nick then moderate(nick, id, msg) end
    end

    -- ключевые слова в обычном чате
    if cfg.invite.kw_on then
        local nick, id, msg = parse_chat(ct)
        if nick and id and msg then keyword_invite(nick, id, msg) end
    end
end

-- Хук чата: вся обработка завёрнута в pcall, чтобы ошибка в разборе не ломала игру.
function sampev.onServerMessage(color, text)
    if not text then return end
    if RT.debug and text:find(S_EM, 1, true) then
        table.insert(RT.last_msgs, 1, strip(text)); if #RT.last_msgs > 40 then table.remove(RT.last_msgs) end
    end
    local ok, err = pcall(handle_message, color, text)
    if not ok then dbg('ошибка в обработчике: ' .. tostring(err)) end
end

-- Журнал диалогов для отладки (/fhdbg, /fhdump).
RT.dlg_log = {}
-- Разбор диалога /stats: ник, номер аккаунта (из [№…]) и пол.
-- Обрабатывается только пока RT.stats_req не истёк, то есть если запросил сам скрипт.
local function stats_dialog(id, title, text)
    if not (RT.stats_req and os.clock() < RT.stats_req) then return false end
    local t = strip(title or '')
    if not (t:find(G('татистик'), 1, true) or t:find(G('ТАТИСТИК'), 1, true)) or not text then return false end
    local ct = strip(text)
    local nick = ct:match(G('Имя %(en%.%):%s*([%w_]+)')) or ct:match(G('Имя:%s*([%a][%w_]+)'))
        or ct:match(G('Ник:%s*([%a][%w_]+)')) or ct:match(G('Nick:%s*([%a][%w_]+)'))
    -- [№892444] в статистике — это номер АККАУНТА, а не ID на сервере
    local acc = ct:match(G('Имя:[^\n]-%[№(%d+)%]'))
    if not nick then return false end
    RT.me_nick = nick
    RT.me_acc = tonumber(acc) or RT.me_acc
    RT.stats_req = nil
    local sex = ct:match(G('Пол:%s*%[?([^%]\n]+)'))
    if sex then cfg.me.female = sex:find(G('Жен'), 1, true) ~= nil; mark() end
    if (cfg.me.nick or '') ~= nick then cfg.me.nick = nick; mark() end
    say(G('Ваш ник определён: ') .. nick .. (RT.me_acc and (' (акк. №' .. RT.me_acc .. ')') or ''))
    lua_thread.create(function() wait(150); sampSendDialogResponse(id, 0, 0, '') end)
    return true
end
-- Хук диалогов: сначала /stats, потом /fmembers; обработанные диалоги скрываются.
function sampev.onShowDialog(id, style, title, b1, b2, text)
    if RT.debug then
        local first = (text or ''):sub(1, 160):gsub('\n', ' / ')
        sampAddChatMessage(G('{66CCFF}[FH dlg] {FFFFFF}id=') .. id .. ' style=' .. style .. ' | ' .. strip(title) .. ' | ' .. strip(first), 0xFFFFFFFF)
        table.insert(RT.dlg_log, 1, { id = id, style = style, title = strip(title), text = strip(text or ''):sub(1, 600) })
        if #RT.dlg_log > 12 then table.remove(RT.dlg_log) end
    end
    local oks, hs = pcall(stats_dialog, id, title, text)
    if oks and hs then return false end
    local ok, hide = pcall(fm_dialog, id, style, title, text)
    if ok and hide then return false end
    if not ok then dbg('ошибка диалога: ' .. tostring(hide)) end
end

---------------------------------------------------------------- CHAT FORMATTING
-- Автоформат сообщений в чат: заглавная буква и точка в конце (cfg.chat_fmt).
function sampev.onSendChat(text)
    if not cfg.chat_fmt or not text then return end
    local t = text
    if #t < 3 then return end
    local b = t:byte(1)
    if not ((b >= 192 and b <= 255) or (b >= 97 and b <= 122) or b == 184) then return end
    t = ucfirst(t)
    if not t:find('[%.%!%?%)%(]$') then t = t .. '.' end
    if t ~= text then return { t } end
end
-- То же для текста после /fam, /vr, /s, /r, /f, /do.
function sampev.onSendCommand(text)
    if not cfg.chat_fmt or not text then return end
    for _, c in ipairs({ '/fam', '/vr', '/s', '/r', '/f', '/do' }) do
        if text:sub(1, #c + 1) == c .. ' ' then
            local body = trim(text:sub(#c + 2))
            if #body < 3 then return end
            local b = body:byte(1)
            if not ((b >= 192 and b <= 255) or (b >= 97 and b <= 122) or b == 184) then return end
            body = ucfirst(body)
            if not body:find('[%.%!%?%)%(]$') then body = body .. '.' end
            local nt = c .. ' ' .. body
            if nt ~= text then return { nt } end
            return
        end
    end
end

---------------------------------------------------------------- BINDER / COMMANDS
-- W — таблица окон imgui (создаётся в части UI); нужна командам.
-- open_player/toggle_main/piar_run/do_dump объявлены заранее, а определены ниже и используются окнами интерфейса.
local W   -- окна (объявлены в части UI), нужны командам
local open_player, toggle_main, piar_run, do_dump   -- нужны окнам интерфейса
do
-- Имена встроенных команд: биндер не должен их перекрывать.
local RESERVED = { fh = true, fi = true, fm = true, stop = true, fai = true, fp = true, fspawn = true,
                   fhdbg = true, fhdump = true, fhstats = true, fn = true }
local registered = {}

-- Подсказка по использованию команды биндера.
local function bind_usage(cmd, mode)
    local hint = (mode == 'id' and '[ID]') or (mode == 'text' and '[текст]') or '[ID] [текст]'
    say('/' .. cmd .. ' ' .. G(hint))
end

-- Выполняет команду биндера b с аргументами a. Режимы: none, id, text, id_text.
local function bind_run(b, a)
    a = trim(a or '')
    local mode = b.arg or 'none'
    local d = tonumber(b.d) or 1.5
    if mode == 'none' then
        q_lines(b.t, d, nil)
    elseif mode == 'id' then
        local id = valid_id(a)
        if not id then return bind_usage(b.cmd, mode) end
        q_lines(b.t, d, id)
    elseif mode == 'text' then
        if a == '' then return bind_usage(b.cmd, mode) end
        q_lines(b.t, d, nil, { arg = a })
    elseif mode == 'id_text' then
        local a1, a2 = a:match('^(%d+)%s+(.+)$')
        local id = valid_id(a1)
        if not id or not a2 then return bind_usage(b.cmd, mode) end
        q_lines(b.t, d, id, { arg2 = a2 })
    end
end

-- Регистрирует команды биндера (/cmd) из cfg.binder; повторно одну и ту же не регистрирует.
local function register_binder()
    for _, b in ipairs(cfg.binder) do
        local cmd = trim(b.cmd or '')
        if cmd ~= '' and not RESERVED[cmd] and not registered[cmd] then
            registered[cmd] = true
            sampRegisterChatCommand(cmd, function(a)
                for _, e in ipairs(cfg.binder) do
                    if e.cmd == cmd and e.on then bind_run(e, a); return end
                end
            end)
        end
    end
end

-- Открывает окно «Действия с игроком».
function open_player(nick)
    if not nick or nick == '' then return end
    RT.sel = { nick = nick }
    W.player[0] = true
end

-- Показать/скрыть главное окно (при открытии обновляет список онлайн, если он старше 2 минут).
function toggle_main()
    W.main[0] = not W.main[0]
    if W.main[0] and os.time() - fm.updated > 120 then fm_request() end
end

-- Отправляет старый шаблон пиара (cfg.piar) в очередь.
function piar_run(p)
    if not p or not p.on then return end
    q_lines(p.t, tonumber(p.d) or 1.5, nil)
end

-- /fhdump — сохраняет последние сообщения и диалоги в debug_dump.txt для отладки.
function do_dump()
    local out = { 'Family Helper ' .. thisScript().version, os.date('%d.%m.%Y %H:%M:%S'), '', '== Сообщения ==' }
    for _, m in ipairs(RT.last_msgs) do out[#out + 1] = U(m) end
    out[#out + 1] = ''; out[#out + 1] = '== Диалоги =='
    for _, d in ipairs(RT.dlg_log) do
        out[#out + 1] = ('id=%s style=%s title=%s'):format(d.id, d.style, U(d.title))
        out[#out + 1] = U(d.text); out[#out + 1] = ''
    end
    write_file(DIR .. '/debug_dump.txt', table.concat(out, '\n'))
    say(G('Сохранено: ') .. DIR .. '/debug_dump.txt')
end

-- Регистрация всех команд скрипта:
-- /fh окно, /fi /fm игрок по ID, /fn «Рядом», /stop остановить отыгровку, /fpr авто-пиар, /fai авто-инвайт,
-- /fp шаблон пиара, /fspawn спавн транспорта, /fhdbg отладка, /fhdump дамп, /fhstats статистика.
local function register_commands()
    sampRegisterChatCommand('fh', toggle_main)
    local function by_id(a)
        local id = valid_id(a)
        if not id then say('/fi [ID]'); return end
        open_player(nick_of(id))
    end
    sampRegisterChatCommand('fn', function() W.pick[0] = not W.pick[0] end)
    sampRegisterChatCommand('fi', by_id)
    sampRegisterChatCommand('fm', by_id)
    sampRegisterChatCommand('stop', function()
        if q_busy() then q_stop(); sayu('Отыгровка остановлена.') else sayu('Нет активной отыгровки.') end
    end)
    sampRegisterChatCommand('fpr', function()
        cfg.pr.on = not cfg.pr.on; mark()
        RT.pr.next_t = 0
        say(G('Авто-пиар: ') .. (cfg.pr.on and G('{00DD00}ВКЛ') or G('{FF5555}ВЫКЛ')))
    end)
    sampRegisterChatCommand('fai', function()
        cfg.invite.auto_on = not cfg.invite.auto_on; mark()
        say(G('Авто-инвайт по радиусу: ') .. (cfg.invite.auto_on and G('{00DD00}ВКЛ') or G('{FF5555}ВЫКЛ')))
    end)
    sampRegisterChatCommand('fp', function(a)
        local i = tonumber(a)
        if i and cfg.piar[i] then piar_run(cfg.piar[i]); return end
        say('/fp [1-' .. #cfg.piar .. ']')
        for k, p in ipairs(cfg.piar) do say(k .. '. ' .. (p.name or '')) end
    end)
    sampRegisterChatCommand('fspawn', function(a) A.spawn(a) end)
    sampRegisterChatCommand('fhdbg', function()
        RT.debug = not RT.debug
        say(G('Отладка: ') .. (RT.debug and G('{00DD00}ВКЛ') or G('{FF5555}ВЫКЛ')))
        if RT.debug then sayu('Диалоги и нераспознанные семейные сообщения будут выводиться в чат. /fhdump — сохранить в файл.') end
    end)
    sampRegisterChatCommand('fhdump', do_dump)
    sampRegisterChatCommand('fhupd', function()
        if RT.upd.state == 'avail' then RT.upd_install() else RT.upd_check(true) end
    end)
    sampRegisterChatCommand('fhstats', function()
        local inv_d, inv_w, inv_m = 0, 0, 0
        for _, e in pairs(cfg.ledger) do
            L_roll(e)
            inv_d = inv_d + (e.day or 0); inv_w = inv_w + (e.week or 0); inv_m = inv_m + (e.month or 0)
        end
        say(G('=== Статистика ==='))
        say(G('Онлайн: ') .. fm.online_n .. G(' | Инвайты — сегодня: ') .. inv_d .. G(', неделя: ') .. inv_w .. G(', месяц: ') .. inv_m)
        say(G('Сессия: ') .. RT.session_inv .. G(' приглашений'))
    end)
    register_binder()
end

---------------------------------------------------------------- MAIN LOOP
-- Следующее время запуска для старых шаблонов пиара (по таблице шаблона).
local piar_next = {}

-- ===== События / МП =====
-- Секунд до ближайшего начала события ev (время по МСК, cfg.mp.tz — смещение от UTC в часах).
function RT.mp_left(ev)
    local sod = (os.time() + (tonumber(cfg.mp.tz) or 3) * 3600) % 86400
    return ((tonumber(ev.h) or 0) * 3600 + (tonumber(ev.m) or 0) * 60 - sod) % 86400
end
RT.mp_sent = {}     -- индекс события -> дата, когда уже отправлено напоминание
-- Напоминание в /fam за cfg.mp.notify_min минут до начала события (раз в сутки на событие).
local function tick_mp()
    local m = cfg.mp
    if not m.notify then return end
    local today = os.date('%Y%m%d')
    for i, ev in ipairs(m.events) do
        local left = RT.mp_left(ev)
        if ev.on and left > 0 and left <= (tonumber(m.notify_min) or 5) * 60 and RT.mp_sent[i] ~= today then
            RT.mp_sent[i] = today
            q_push(G('/fam [MP] Через %d мин. начало: %s! Собираемся.'):format(math.ceil(left / 60), ev.name or ''))
            RT.toast('Скоро: ' .. U(ev.name or ''), 'warn')
        end
    end
end

-- Планировщик авто-пиара: идёт по cfg.pr.items по кругу, пропуская выключенные пункты и пункты на КД.
-- У каналов /vr /al /s есть общий КД (cfg.pr.cd_*). После отправки ждёт gap пункта + случайные 0..jit секунд.
-- авто-пиар: каждое сообщение — отдельный пункт (вкл/выкл, свой КД повтора, пауза после отправки);
-- идём по списку по кругу, пункты на КД пропускаем; у каналов /vr /al /s есть общий КД
local function tick_pr(force)
    local c = cfg.pr
    if not c or (not c.on and not force) or (q_busy() and not force) then return end
    local now = os.time()
    local st = RT.pr
    if now < st.next_t and not force then return end
    local items = c.items or {}
    local n = #items
    if n == 0 then return end
    if st.pi > n or st.pi < 1 then st.pi = 1 end
    for off = 0, n - 1 do
        local i = ((st.pi - 1 + off) % n) + 1
        local it = items[i]
        if it.on and (it.t or '') ~= '' then
            local ch = (it.t:match('^/(%a+)') or ''):lower()
            local ccd = tonumber(c['cd_' .. ch]) or 0
            if now - (st.last[it] or 0) >= (tonumber(it.cd) or 0) and now - (st.lastch[ch] or 0) >= ccd then
                q_lines(it.t, 1.0, nil)
                st.last[it], st.lastch[ch] = now, now
                st.pi = i + 1
                st.n = st.n + 1; st.last_text = it.t
                st.next_t = now + math.max(2, tonumber(it.gap) or 7) + math.random(0, math.max(0, tonumber(c.jit) or 0))
                return
            end
        end
    end
end
-- Старые шаблоны пиара (cfg.piar) с автозапуском раз в every секунд.
-- «Пиар сейчас»: отправляет следующее подходящее сообщение, не дожидаясь паузы (даже при выключенном авто-пиаре).
function RT.pr_now() tick_pr(true) end

local function tick_piar()
    if q_busy() then return end
    local now = os.time()
    for _, p in ipairs(cfg.piar) do
        if p.on and p.auto then
            if not piar_next[p] then piar_next[p] = now + (tonumber(p.every) or 300) end
            if now >= piar_next[p] then
                piar_next[p] = now + (tonumber(p.every) or 300) + math.random(0, math.max(0, tonumber(p.jitter) or 0))
                piar_run(p)
                return
            end
        end
    end
end

-- Авто-инвайт игроков рядом: берёт ближайшего, на кого ещё можно потратить попытку
-- (не в семье, не в ЧС, не отказавшего недавно, лимит max_tries). Не чаще раза в cfg.invite.delay секунд.
-- авто-инвайт: всегда быстрый (только /faminvite, без РП-строк); одному и тому же — не чаще раза в repeat_sec (60)
local function tick_auto_invite()
    if not cfg.invite.auto_on then return end
    if #Q > 2 then return end
    local now = os.time()
    if now - RT.last_auto_invite < math.max(2, tonumber(cfg.invite.delay) or 5) then return end
    local rep = (tonumber(cfg.invite.repeat_sec) or 60) + 1
    local cd = tonumber(cfg.invite.refuse_cd) or 300
    for _, p in ipairs(nearby_players(cfg.invite.radius or 5)) do
        local last = RT.invited[p.id]
        local e = track_find(p.nick)
        local refused = e and e.st == 'no' and now - (e.t2 or e.t) < cd
        if not (last and now - last < rep) and not refused and not RT.blocked_nick[p.nick]
           and not RT.joined[p.nick] and not in_family(p.nick) and not bl_find(p.nick) and RT.can_try(p.nick) then
            RT.last_auto_invite = now
            A.invite_quick(p.id)
            return
        end
    end
end

-- Данные меню семьи (интерфейс 115, sub 1) и вход в игру. Блок оформлен как do ... end, чтобы не расходовать локальные переменные.
-- данные меню семьи (interface 115 / sub 1)
do
-- true, если строка — корректный UTF-8 (серверные данные могут приходить и так, и в CP1251).
local function is_utf8(s)
    return not (s:gsub('[\194-\244][\128-\191]+', '')):find('[\128-\255]')
end
local function to_mem(s)       -- строка с сервера → внутренняя кодировка (CP1251)
    s = tostring(s or '')
    if s:find('[\128-\255]') and is_utf8(s) then return G(s) end
    return s
end
RT.to_mem = to_mem
-- Разбор JSON данных семьи: уровень, репутация, склад, монеты, депозит, PayDay, опыт, альянс, флаг, квартира, описание, совет семьи.
function RT.fam_parse(js)
    local ok, t = pcall(decodeJson, js or '')
    if not ok or type(t) ~= 'table' then return end
    local f = {}
    for _, k in ipairs({ 'reputation', 'money', 'coins', 'deposit', 'payDay', 'level', 'currentExp', 'totalExp' }) do f[k] = tonumber(t[k]) or 0 end
    for _, k in ipairs({ 'aliance', 'flag', 'apart', 'message' }) do f[k] = to_mem(t[k]) end
    f.leaders = {}
    for _, l in ipairs(type(t.leaders) == 'table' and t.leaders or {}) do
        f.leaders[#f.leaders + 1] = { name = to_mem(l.name), role = to_mem(l.role), online = (l.online == 1 or l.online == true) }
    end
    RT.fam, RT.fam_t = f, os.time()
end
-- Запрос данных семьи: открывает меню командой /fammenu (поэтому окно игры придётся закрыть вручную).
-- запрос данных семьи: меню при этом на экране не появляется
function RT.fam_request()
    RT.fam_wait = os.clock()
    q_push('/fammenu')
end

-- Автореконнект и автовход (интерфейс 9 — авторизация).
-- ===== автореконнект и автовход =====
-- Всплывающая подсказка Arizona (эмуляция пакета).
local function tip(text)    -- всплывающая подсказка Arizona
    pcall(function()
        local bs = raknetNewBitStream()
        raknetBitStreamWriteInt8(bs, 143); raknetBitStreamWriteBool(bs, true)
        raknetBitStreamWriteInt16(bs, #text); raknetBitStreamWriteInt8(bs, 0); raknetBitStreamWriteString(bs, text)
        raknetEmulPacketReceiveBitStream(220, bs); raknetDeleteBitStream(bs)
    end)
end
-- Отправляет серверу «нажатие» на элемент CEF-интерфейса (пакет 220/63).
local function frontend_click(iface, id, sub, json)
    local bs = raknetNewBitStream()
    raknetBitStreamWriteInt8(bs, 220); raknetBitStreamWriteInt8(bs, 63); raknetBitStreamWriteInt8(bs, iface)
    raknetBitStreamWriteInt32(bs, id); raknetBitStreamWriteInt32(bs, sub)
    raknetBitStreamWriteInt16(bs, #json); raknetBitStreamWriteString(bs, json)
    raknetSendBitStreamEx(bs, 1, 7, 1); raknetDeleteBitStream(bs)
end
-- JSON с логином и паролем для автовхода.
local function rc_login_json()
    local ok, js = pcall(encodeJson, { password = cfg.rc.password, username = cfg.rc.login })
    return ok and js or ''
end
-- Обработка пакетов окна входа: sub 0 — ввести логин/пароль, 3 — результат (spawn / user_already_game / error), 8 — список мест появления.
function RT.login_packet(sub, js)
    local c = cfg.rc
    if sub == 8 then
        c.spawn_json = js or ''; mark()
    end
    if not c.auto_login or c.login == '' or c.password == '' then return end
    if sub == 0 then
        lua_thread.create(function() wait(300); tip(G('[FH] Авторизация: ') .. c.login); frontend_click(9, 0, 0, rc_login_json()) end)
    elseif sub == 3 then
        if js == 'spawn' then
            RT.login_try = 0
            lua_thread.create(function() wait(300); tip(G('[FH] Спавн...')); frontend_click(9, 6, 0, tostring(c.spawn or 0)) end)
        elseif js == 'user_already_game' then
            RT.login_try = (RT.login_try or 0) + 1
            if RT.login_try <= 5 then
                lua_thread.create(function() wait(2000); frontend_click(9, 0, 0, rc_login_json()) end)
            end
        elseif js == 'error' then
            sayu('{FF4444}Неверный логин или пароль автовхода')
        end
    end
end
-- Разрывает соединение и эмулирует его потерю — клиент переподключается сам.
local function do_reconnect()
    local ok, sf = pcall(require, 'sampfuncs')
    if not ok then return end
    local bs = raknetNewBitStream()
    raknetBitStreamWriteInt8(bs, sf.PACKET_DISCONNECTION_NOTIFICATION)
    raknetSendBitStreamEx(bs, sf.SYSTEM_PRIORITY, sf.RELIABLE, 0)
    raknetDeleteBitStream(bs)
    bs = raknetNewBitStream()
    raknetEmulPacketReceiveBitStream(sf.PACKET_CONNECTION_LOST, bs)
    raknetDeleteBitStream(bs)
end
-- Планирует реконнект через cfg.rc.delay секунд (повторный запрос во время ожидания игнорируется).
local function reconnect_later(why)
    if RT.rc_active then return end
    RT.rc_active = true
    sayu(why .. ', переподключаюсь...')
    lua_thread.create(function()
        local ms = math.max(100, (tonumber(cfg.rc.delay) or 5) * 1000)
        while ms > 0 and RT.rc_active do
            printStringNow(G(('Реконнект через %.1f c'):format(ms / 1000)), 1000)
            wait(500); ms = ms - 500
        end
        if RT.rc_active then pcall(do_reconnect) end
        RT.rc_active = false
    end)
end
-- События соединения: каждое включается своей галочкой в «Настройки → Вход».
function sampev.onConnectionBanned()          if cfg.rc.on and cfg.rc.on_banned then reconnect_later('Бан') end end
function sampev.onConnectionClosed()          if cfg.rc.on and cfg.rc.on_kicked then reconnect_later('Соединение закрыто') end end
function sampev.onConnectionRejected()        if cfg.rc.on and cfg.rc.on_rejected then reconnect_later('Сервер отклонил подключение') end end
function sampev.onConnectionPasswordInvalid() if cfg.rc.on and cfg.rc.on_password then reconnect_later('Неверный пароль сервера') end end
function sampev.onConnectionRequestAccepted() RT.rc_active = false end
end

-- ===== Обновление с GitHub =====
-- update.json в репозитории: {"version":"6.1","url":"<прямая ссылка на .lua>","changelog":"что нового"}.
-- Если url не указан, берётся UPD_FALLBACK_URL. Скачанный файл ставится только если это тот же скрипт
-- (совпадает script_name), его версия выше текущей и он компилируется; старый файл сохраняется как .bak.
local UPD_JSON_URL     = 'https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/update/update.json'
local UPD_FALLBACK_URL = 'https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/script/%5BD%5DFH.lua'
-- состояние для интерфейса: idle | check | ok | avail | load | done | fail
RT.upd = { state = 'idle', remote = nil, url = nil, notes = '', msg = '', t = 0 }

-- HTTP GET в отдельном потоке effil (через библиотеку requests), чтобы игра не подвисала.
-- Возвращает тело ответа или nil, код_ошибки.
local function http_get(url, timeout)
    local ok, effil = pcall(require, 'effil')
    if not ok or not effil then return nil, 'no_effil' end
    local th = effil.thread(function(u, tmo)
        local okr, req = pcall(require, 'requests')
        if not okr then return '\1no_requests\1' end
        local oks, resp = pcall(req.request, 'GET', u, { timeout = tmo })
        if not oks or not resp then return '\1failed\1' end
        if tonumber(resp.status_code) and tonumber(resp.status_code) ~= 200 then return '\1http' .. tostring(resp.status_code) .. '\1' end
        return tostring(resp.text or '')
    end)(url, math.min(timeout or 20, 30))
    local deadline = os.clock() + (timeout or 20)
    while os.clock() < deadline do
        local st, err = th:status()
        if err or st == 'canceled' then return nil, 'failed' end
        if st == 'completed' then
            local okg, raw = pcall(function() return th:get() end)
            if not okg then return nil, 'failed' end
            raw = raw or ''
            local mark_ = raw:match('^\1(%w+)\1')
            if mark_ then return nil, mark_ end
            return raw
        end
        wait(100)
    end
    pcall(function() th:cancel() end)
    return nil, 'timeout'
end

-- Сравнение версий «6.1.2» и «6.0»: 1 — a новее, -1 — старее, 0 — равны.
local function ver_cmp(a, b)
    local function parts(v) local t = {}; for n in tostring(v or ''):gmatch('%d+') do t[#t + 1] = tonumber(n) end; return t end
    local x, y = parts(a), parts(b)
    for i = 1, math.max(#x, #y) do
        local p, q = x[i] or 0, y[i] or 0
        if p ~= q then return p > q and 1 or -1 end
    end
    return 0
end

local UPD_ERR = {
    no_effil = 'нет библиотеки effil', no_requests = 'нет библиотеки requests', timeout = 'нет ответа от GitHub',
    failed = 'сервер недоступен', parse = 'update.json повреждён',
}
local function upd_fail(msg)
    RT.upd.state, RT.upd.msg = 'fail', msg
    RT.toast(msg, 'bad')
end

-- Проверка наличия новой версии. manual=true — пользователь нажал кнопку (сообщаем и «обновлений нет»).
function RT.upd_check(manual)
    local u = RT.upd
    if u.state == 'check' or u.state == 'load' then return end
    u.state, u.msg = 'check', ''
    lua_thread.create(function()
        local body, err = http_get(UPD_JSON_URL, 15)
        if not body then return upd_fail('Проверка обновления: ' .. (UPD_ERR[err] or tostring(err))) end
        local ok, j = pcall(decodeJson, body)
        if not ok or type(j) ~= 'table' or not j.version then return upd_fail('Проверка обновления: ' .. UPD_ERR.parse) end
        u.remote, u.t = tostring(j.version), os.time()
        u.url = tostring(j.url or j.script_url or j.download or UPD_FALLBACK_URL)
        local notes = j.changelog or j.notes or j.changes or ''
        if type(notes) == 'table' then notes = table.concat(notes, '\n') end
        u.notes = tostring(notes)
        if ver_cmp(u.remote, thisScript().version) > 0 then
            u.state = 'avail'
            RT.toast('Доступна версия ' .. u.remote, 'warn')
            sayu('Доступно обновление: ' .. u.remote .. ' (у вас ' .. thisScript().version .. '). Установить: /fhupd')
        else
            u.state = 'ok'
            if manual then RT.toast('Установлена последняя версия', 'ok') end
        end
    end)
end

-- Скачивает и ставит новую версию, затем перезагружает скрипт.
function RT.upd_install()
    local u = RT.upd
    if u.state ~= 'avail' and u.state ~= 'fail' then return end
    u.state, u.msg = 'load', ''
    lua_thread.create(function()
        local body, err = http_get(u.url or UPD_FALLBACK_URL, 40)
        if not body then return upd_fail('Скачивание: ' .. (UPD_ERR[err] or tostring(err))) end
        -- проверки: тот же скрипт, версия выше, файл компилируется
        local my_name = thisScript().name
        local name = body:match("script_name%s*%(%s*['\"]([^'\"]+)['\"]")
        local ver  = body:match("script_version%s*%(%s*['\"]([^'\"]+)['\"]")
        if name ~= my_name then return upd_fail('В репозитории другой скрипт (' .. tostring(name) .. '), обновление отменено') end
        if not ver or ver_cmp(ver, thisScript().version) <= 0 then return upd_fail('Версия в файле (' .. tostring(ver) .. ') не новее текущей') end
        local compile = loadstring or load
        local okc, cerr = pcall(compile, body)
        if not okc or not cerr then return upd_fail('Скачанный файл не компилируется') end
        local path = thisScript().path
        local old = read_file(path)
        if old then write_file(path .. '.bak', old) end
        local f = io.open(path, 'wb')
        if not f then return upd_fail('Нет доступа на запись: ' .. path) end
        f:write(body); f:close()
        u.state, u.msg = 'done', ver
        RT.toast('Обновлено до ' .. ver .. ', перезагрузка...', 'ok')
        sayu('Обновлено до версии ' .. ver .. '. Перезагружаю скрипт...')
        wait(1500)
        thisScript():reload()
    end)
end

-- Точка входа скрипта: ждёт спавна, регистрирует команды и очередь, подписывается на пакеты интерфейсов,
-- затем раз в 0.2 с обслуживает планировщики (пиар, авто-инвайт, трекер, пачки поздравлений) и раз в минуту сохраняет настройки.
function main()
    if type(isSampLoaded) == 'function' and not isSampLoaded() then return end
    if type(isSampfuncsLoaded) == 'function' and not isSampfuncsLoaded() then return end
    while not isSampAvailable() do wait(100) end
    while not sampIsLocalPlayerSpawned() do wait(500) end

    W = W or {}
    register_commands()
    -- Фоновый поток очереди исходящих сообщений
    lua_thread.create(q_worker)
    -- пакеты интерфейсов Arizona (220/84). Читаем их ТОЛЬКО когда это нужно (запрос данных семьи / автовход) и
    -- никогда не блокируем: во время инвайтов пакеты не трогаем, чтобы не ломать игровые интерфейсы.
    pcall(function()
        addEventHandler('onReceivePacket', function(id, bs)
            if id ~= 220 then return end
            local clk = os.clock()
            local want_fam = RT.fam_wait and clk - RT.fam_wait < 8
            local want_login = cfg.rc.auto_login
            if not want_fam and not want_login then return end
            local iface, sub, js
            pcall(function()
                raknetBitStreamIgnoreBits(bs, 8)
                if raknetBitStreamReadInt8(bs) == 84 then
                    iface, sub = raknetBitStreamReadInt8(bs), raknetBitStreamReadInt8(bs)
                    local len = raknetBitStreamReadInt16(bs); local enc = raknetBitStreamReadInt8(bs)
                    js = (enc ~= 0) and raknetBitStreamDecodeString(bs, len + enc) or raknetBitStreamReadString(bs, len)
                end
            end)
            pcall(raknetBitStreamResetReadPointer, bs)
            if not iface then return end
            if iface == 115 and sub == 1 and want_fam then RT.fam_parse(js)
            elseif iface == 9 and want_login then RT.login_packet(sub, js) end
        end)
    end)
    say(G('v') .. thisScript().version .. G(' загружен. Меню: {FFA500}/fh{FFFFFF}, игрок: {FFA500}/fi [ID]{FFFFFF}, стоп: {FFA500}/stop'))
    if (cfg.me.name or '') == '' then
        cfg.me.name = ru_nick(my_nick()); mark()
    end

    lua_thread.create(function()
        wait(3000)
        if my_id() < 0 or my_nick() == '' then RT.stats_req = os.clock() + 12; q_push('/stats') end
        wait(6000); fm_request()
        wait(12000)
        if cfg.upd and cfg.upd.auto then RT.upd_check(false) end
    end)

    local t_save, t_slow = os.clock(), 0
    while true do
        wait(200)
        local ok, err = pcall(function()
            flush_batch()
            track_tick()
            tick_piar()
            tick_pr()
            tick_mp()
            tick_auto_invite()
            if os.clock() >= t_slow then
                t_slow = os.clock() + 1.0
                if cfg.ui.fb or W.pick[0] or W.main[0] then RT.nearby = nearby_players(cfg.ui.radius or 15) else RT.nearby = {} end
            end
            if os.clock() - t_save > 60 then
                t_save = os.clock()
                if dirty_cfg then save_cfg() end
                if dirty_log then save_journal() end
            end
        end)
        if not ok then dbg('main loop: ' .. tostring(err)) end
    end
end

-- При выгрузке скрипта сохраняет настройки и журнал.
function onScriptTerminate(scr, quit)
    if scr == thisScript() then
        pcall(save_cfg)
        pcall(save_journal)
    end
end
end

---------------------------------------------------------------- UI: БАЗА
-- Базовые типы imgui и размер экрана (в пикселях).
local ImVec2, ImVec4 = imgui.ImVec2, imgui.ImVec4
local sizeX, sizeY = getScreenResolution()

-- W — булевы флаги трёх окон: главное, действия с игроком, «Рядом» (выбор игроков). Глобальная: используется командами из части 4.
W = {
    main   = imgui.new.bool(false),
    player = imgui.new.bool(false),
    pick   = imgui.new.bool(false),
}
-- UI — состояние интерфейса, которое не нужно сохранять: активная вкладка и подвкладки, фильтры, поля ввода.
local UI = {
    tab = 1, sub = {}, jfilter = 0, tr_edit = false, fix = {}, to_top = false,
    f_online = { t = '' }, f_journal = { t = '' }, f_bl = { name = '', reason = '' },
    act = { reason = '', minutes = 30, rank = 1 }, act_nick = nil,
}
-- C — кэш imgui-буферов полей по ключу; ARM — таймеры кнопок с подтверждением.
local C, ARM = {}, {}
-- T — цвета текущей темы (заполняется в apply_theme).
local T = {}            -- цвета темы (заполняется в apply_theme)
-- X — служебные функции и состояние интерфейса (поля ввода, прокрутка, пресеты).
-- X.nodraw = true включает упрощённую отрисовку без DrawList, если кастомная не поддерживается клиентом.
local X = { nodraw = false }

X.uc, X.ut = 1, 0
-- Масштаб интерфейса: из настроек или авто (по DPI на MonetLoader, по высоте экрана на ПК). Кэшируется на 1 секунду.
local function UIS()
    local k = cfg.ui.scale
    local now = os.clock()
    if X.uk == k and now - X.ut < 1 then return X.uc end
    X.uk, X.ut = k, now
    local s = tonumber(cfg.ui.scale) or 0
    if s <= 0 then
        if IS_MONET then s = MONET_DPI_SCALE or 1.0
        else
            local _, h = getScreenResolution()
            s = math.max(1.0, math.min(2.0, h / 768))
        end
    end
    X.uc = s
    return s
end

-- Осветляет/затемняет цвет множителем f.
local function shade(v, f) return ImVec4(math.min(1, v.x * f), math.min(1, v.y * f), math.min(1, v.z * f), v.w or 1) end
-- Тот же цвет с другой прозрачностью.
local function alpha(v, a) return ImVec4(v.x, v.y, v.z, a) end
-- ImVec4 -> упакованный цвет для DrawList.
local function col32(v) return imgui.GetColorU32Vec4(v) end

---------------------------------------------------------------- ТЕМА: чистый чёрный (#000) + гармоничная палитра
-- Все акценты и статусные цвета подобраны в OKLCH с одинаковой светлотой и насыщенностью, поэтому выглядят как одно семейство.
-- Палитра акцентов: имя, цвет для тёмной темы, цвет для светлой.
local ACC = {
    { 'Crimson',      { 0.882, 0.114, 0.282 }, { 0.780, 0.070, 0.220 } },
    { 'Cyber Cyan',   { 0.024, 0.714, 0.831 }, { 0.000, 0.500, 0.620 } },
    { 'Royal Gold',   { 0.961, 0.620, 0.043 }, { 0.700, 0.420, 0.000 } },
    { 'Toxic Purple', { 0.659, 0.333, 0.969 }, { 0.470, 0.220, 0.760 } },
    { 'Мята',         { 0.402, 0.801, 0.586 }, { 0.000, 0.555, 0.317 } },
    { 'Лазурь',       { 0.417, 0.737, 0.998 }, { 0.000, 0.478, 0.774 } },
}
-- Номер выбранного акцента (с защитой от выхода за пределы).
local function acc_index()
    local i = tonumber(cfg.ui.acc) or 1
    if i < 1 or i > #ACC then i = 1 end
    return i
end

-- Применяет тему: заполняет T и стиль imgui (цвета, скругления, рамки, отступы) с учётом масштаба.
local function apply_theme()
    local k = UIS()
    local st = imgui.GetStyle()
    local c = st.Colors
    local lt = cfg.ui.light and true or false
    local function v4(r, g, b, al) return ImVec4(r, g, b, al or 1) end
    local function rgb(t, al) return ImVec4(t[1], t[2], t[3], al or 1) end

    local a = rgb(ACC[acc_index()][lt and 3 or 2])
    if lt then
        T.text, T.dim = v4(0.10, 0.10, 0.13), v4(0.42, 0.44, 0.50)
        T.bg, T.card, T.card2 = v4(0.965, 0.968, 0.980, cfg.ui.alpha), v4(1, 1, 1, 0.9), v4(0.945, 0.950, 0.968)
        T.row, T.row_hv = v4(0.925, 0.932, 0.955), v4(0.875, 0.888, 0.925)
        T.sec, T.sec_hv, T.sec_ac = v4(0.885, 0.895, 0.930), v4(0.835, 0.850, 0.900), v4(0.785, 0.805, 0.870)
        T.frame, T.frame_hv, T.off, T.line = v4(0.905, 0.915, 0.945), v4(0.860, 0.875, 0.920), v4(0.745, 0.765, 0.820), v4(0.86, 0.87, 0.90)
        T.ok, T.warn, T.bad = v4(0, 0.535, 0.295), v4(0.731, 0.455, 0), v4(0.786, 0.225, 0.227)
        T.on = v4(1, 1, 1)
    else
        T.text, T.dim = v4(0.945, 0.945, 0.965), v4(0.545, 0.555, 0.615)
        T.bg, T.card, T.card2 = v4(0, 0, 0, cfg.ui.alpha), v4(0.050, 0.050, 0.060, 1), v4(0.088, 0.088, 0.104, 1)
        T.row, T.row_hv = v4(0.108, 0.108, 0.126), v4(0.158, 0.158, 0.182)
        T.sec, T.sec_hv, T.sec_ac = v4(0.135, 0.135, 0.156), v4(0.190, 0.190, 0.216), v4(0.245, 0.245, 0.276)
        T.frame, T.frame_hv, T.off, T.line = v4(0.092, 0.092, 0.108), v4(0.130, 0.130, 0.150), v4(0.250, 0.250, 0.290), v4(0.14, 0.14, 0.17)
        T.ok, T.warn, T.bad = v4(0.388, 0.822, 0.562), v4(0.933, 0.754, 0.355), v4(0.964, 0.423, 0.428)
        T.on = v4(0.02, 0.02, 0.03)          -- тёмный текст на цветных кнопках: контрастно и спокойно
    end
    T.accent, T.white = a, v4(1, 1, 1)

    st.WindowRounding, st.ChildRounding, st.FrameRounding = 10 * k, 8 * k, 7 * k
    st.GrabRounding, st.ScrollbarRounding, st.PopupRounding = 7 * k, 8 * k, 8 * k
    st.WindowBorderSize, st.ChildBorderSize, st.FrameBorderSize = 1, 1, 0
    pcall(function() st.TabRounding = 6 * k end)
    st.WindowPadding = ImVec2(14 * k, 12 * k)
    st.FramePadding = ImVec2(10 * k, 7 * k)
    st.ItemSpacing = ImVec2(10 * k, 8 * k)
    st.ItemInnerSpacing = ImVec2(8 * k, 6 * k)
    st.ScrollbarSize = 16 * k              -- шире: удобнее попадать пальцем
    st.GrabMinSize = 18 * k

    c[imgui.Col.Text]             = T.text
    c[imgui.Col.TextDisabled]     = T.dim
    c[imgui.Col.WindowBg]         = T.bg
    c[imgui.Col.ChildBg]          = T.card
    c[imgui.Col.PopupBg]          = alpha(T.card2, 0.98)
    c[imgui.Col.Border]           = T.line
    c[imgui.Col.FrameBg]          = T.frame
    c[imgui.Col.FrameBgHovered]   = T.frame_hv
    c[imgui.Col.FrameBgActive]    = T.sec
    c[imgui.Col.TitleBg]          = T.card2
    c[imgui.Col.TitleBgActive]    = T.card2
    c[imgui.Col.TitleBgCollapsed] = T.card2
    pcall(function()
        c[imgui.Col.Tab]                 = T.sec
        c[imgui.Col.TabHovered]          = alpha(a, 0.55)
        c[imgui.Col.TabActive]           = alpha(a, 0.75)
        c[imgui.Col.TabUnfocused]        = T.sec
        c[imgui.Col.TabUnfocusedActive]  = alpha(a, 0.55)
    end)
    c[imgui.Col.Button]           = T.sec
    c[imgui.Col.ButtonHovered]    = T.sec_hv
    c[imgui.Col.ButtonActive]     = T.sec_ac
    c[imgui.Col.Header]           = T.row
    c[imgui.Col.HeaderHovered]    = T.row_hv
    c[imgui.Col.HeaderActive]     = T.sec
    c[imgui.Col.CheckMark]        = a
    c[imgui.Col.SliderGrab]       = a
    c[imgui.Col.SliderGrabActive] = shade(a, 1.12)
    c[imgui.Col.Separator]        = T.line
    c[imgui.Col.ScrollbarBg]      = ImVec4(0, 0, 0, 0)
    c[imgui.Col.ScrollbarGrab]    = alpha(a, 0.50)
    c[imgui.Col.ScrollbarGrabHovered] = alpha(a, 0.75)
    c[imgui.Col.ScrollbarGrabActive]  = a
    c[imgui.Col.TextSelectedBg]   = alpha(a, 0.35)
end

local FONT_OK = false
imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    -- Кириллица: как и в рабочем хелпере, грузим trebucbd.ttf с кириллическими диапазонами
    pcall(function()
        local path
        if IS_MONET then path = ROOT .. '/lib/mimgui/trebucbd.ttf'
        else path = getFolderPath(0x14) .. '\\trebucbd.ttf' end
        if doesFileExist(path) then
            local io_ = imgui.GetIO()
            io_.Fonts:Clear()
            io_.Fonts:AddFontFromFileTTF(path, 14 * UIS(), nil, io_.Fonts:GetGlyphRangesCyrillic())
            FONT_OK = true
        end
    end)
    apply_theme()
end)

---------------------------------------------------------------- ПРИМИТИВЫ (ровная сетка, единая высота элементов)
-- Короткое имя для SameLine.
local function same() imgui.SameLine() end
-- Уникальный ключ поля: таблица + имя (для ID элементов imgui).
local function tkey(t, k) return tostring(t) .. ':' .. tostring(k) end
-- Ограничение числа диапазоном.
local function clamp(v, lo, hi)
    if lo and v < lo then v = lo end
    if hi and v > hi then v = hi end
    return v
end
-- Время в виде ДД.ММ ЧЧ:ММ.
local function fmt_time(t) return os.date('%d.%m %H:%M', t) end
-- Горизонтальный промежуток между элементами.
local function gap() return imgui.GetStyle().ItemSpacing.x end
-- ширина одной колонки из n с учётом промежутков (небольшой запас справа под скроллбар)
local function colw(n)
    local g = gap()
    return math.floor((imgui.GetContentRegionAvail().x - g * (n - 1) - 1) / n)
end
-- Стандартная высота кнопки и строки (с учётом масштаба).
local function BH() return 38 * UIS() end          -- стандартная высота кнопки/строки

-- Приглушённый текст.
local function dim(text) imgui.TextColored(T.dim, text) end
-- Приглушённый текст с переносом.
local function dimw(text)
    imgui.PushStyleColor(imgui.Col.Text, T.dim); imgui.TextWrapped(text); imgui.PopStyleColor()
end
-- Крупный текст (увеличивает шрифт окна на время вызова).
local function big(text, colv, scale)
    local ok = pcall(imgui.SetWindowFontScale, scale or 1.35)
    imgui.TextColored(colv or T.text, text)
    if ok then pcall(imgui.SetWindowFontScale, 1.0) end
end

-- заголовок раздела: акцентная полоска + текст
local function hdr(text)
    local S = UIS()
    imgui.Dummy(ImVec2(0, 4 * S))
    local p = imgui.GetCursorScreenPos()
    local fh = imgui.GetTextLineHeight()
    pcall(function()
        imgui.GetWindowDrawList():AddRectFilled(ImVec2(p.x, p.y + 1), ImVec2(p.x + 4 * S, p.y + fh - 1), col32(T.accent), 2 * S)
    end)
    imgui.SetCursorPosX(imgui.GetCursorPosX() + 12 * S)
    imgui.TextColored(T.accent, text)
    imgui.Dummy(ImVec2(0, 2 * S))
end

-- кнопка. kind: nil (нейтральная) | 'pri' | 'ok' | 'bad' | ImVec4 (свой цвет)
local function btn(label, w, h, kind)
    local c1
    if type(kind) == 'table' then c1 = kind
    elseif kind == 'pri' then c1 = T.accent
    elseif kind == 'ok' then c1 = T.ok
    elseif kind == 'bad' then c1 = T.bad end
    local n = 0
    if c1 then
        imgui.PushStyleColor(imgui.Col.Button, c1)
        imgui.PushStyleColor(imgui.Col.ButtonHovered, shade(c1, 1.10))
        imgui.PushStyleColor(imgui.Col.ButtonActive, shade(c1, 0.80))
        imgui.PushStyleColor(imgui.Col.Text, T.on)
        n = 4
    end
    if not h or h == 0 then h = BH() end
    local r = imgui.Button(label, ImVec2(w or 0, h))
    if n > 0 then imgui.PopStyleColor(n) end
    return r
end
-- Кнопка с подтверждением: первое нажатие меняет подпись на «Подтвердить?», второе (в течение 4 с) выполняет fn.
local function confirm_btn(label, id, w, h, fn, kind)
    local armed = ARM[id] and os.clock() < ARM[id]
    if btn((armed and 'Подтвердить?' or label) .. '##c_' .. id, w, h, armed and 'bad' or (kind or 'bad')) then
        if armed then ARM[id] = nil; fn() else ARM[id] = os.clock() + 4 end
    end
end

-- Дочерняя область с защитой: ошибка внутри fn выводится в окне и не ломает кадр.
local function child(id, w, h, border, fn, flags)
    if imgui.BeginChild(id, ImVec2(w, h), border, flags or 0) then
        local ok, err = pcall(fn)
        if not ok then imgui.TextColored(T.bad, 'Ошибка: ' .. tostring(err)) end
    end
    imgui.EndChild()
end
-- Карточка: дочерняя область с фоном T.card2.
local function card(id, w, h, fn)
    imgui.PushStyleColor(imgui.Col.ChildBg, T.card2)
    child(id, w, h, true, fn)
    imgui.PopStyleColor()
end

-- переключатель-«таблетка» (по умолчанию на всю ширину строки; w — фиксированная ширина)
local function toggle(label, t, k, w0, sfx)
    local S = UIS()
    local uid = tkey(t, k) .. (sfx or '')
    local on = t[k] and true or false
    if X.nodraw then
        local c = C[tkey(t, k) .. 'b']
        if not c then c = imgui.new.bool(false); C[tkey(t, k) .. 'b'] = c end
        c[0] = on
        if imgui.Checkbox(label .. '##' .. uid, c) then t[k] = c[0]; mark(); return true end
        return false
    end
    local h = BH()
    local w = w0 or imgui.GetContentRegionAvail().x
    local p = imgui.GetCursorScreenPos()
    local clicked = imgui.InvisibleButton('##tg' .. uid, ImVec2(w, h))
    local hov = imgui.IsItemHovered() or imgui.IsItemActive()
    local ok = pcall(function()
        local dl = imgui.GetWindowDrawList()
        dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(hov and T.row_hv or T.row), 10 * S)
        local th = imgui.GetTextLineHeight()
        dl:AddText(ImVec2(p.x + 14 * S, p.y + (h - th) / 2), col32(T.text), label)
        local pw, ph = 46 * S, 24 * S
        local px, py = p.x + w - pw - 12 * S, p.y + (h - ph) / 2
        dl:AddRectFilled(ImVec2(px, py), ImVec2(px + pw, py + ph), col32(on and T.accent or T.off), ph / 2)
        local kd = ph - 6 * S
        local kx = on and (px + pw - kd - 3 * S) or (px + 3 * S)
        dl:AddRectFilled(ImVec2(kx, py + 3 * S), ImVec2(kx + kd, py + 3 * S + kd), col32(on and T.on or T.text), kd / 2)
    end)
    if not ok then X.nodraw = true end
    if clicked then t[k] = not on; mark(); return true end
    return false
end

-- строка списка (кликабельная): слева текст, справа приглушённый
local function list_row(key, left, right, tint)
    local S = UIS()
    local h = 42 * S
    if X.nodraw then
        return imgui.Selectable(left .. '  ' .. (right or '') .. '##' .. key, false, 0, ImVec2(0, h))
    end
    local w = imgui.GetContentRegionAvail().x
    local p = imgui.GetCursorScreenPos()
    local clicked = imgui.InvisibleButton('##lr' .. key, ImVec2(w, h))
    local hv = imgui.IsItemHovered() or imgui.IsItemActive()
    local ok = pcall(function()
        local dl = imgui.GetWindowDrawList()
        dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(hv and T.row_hv or T.row), 10 * S)
        local th = imgui.GetTextLineHeight()
        dl:AddText(ImVec2(p.x + 14 * S, p.y + (h - th) / 2), col32(tint or T.text), left)
        if right and right ~= '' then
            local sz = imgui.CalcTextSize(right)
            dl:AddText(ImVec2(p.x + w - sz.x - 14 * S, p.y + (h - th) / 2), col32(T.dim), right)
        end
    end)
    if not ok then X.nodraw = true end
    return clicked
end

-- «ярлыки» (фильтры, подвкладки): переносятся на новую строку по ширине
local function chips(labels, sel, key)
    local S = UIS()
    local g = gap()
    local avail = imgui.GetContentRegionAvail().x
    local used, pick = 0, nil
    for i, lb in ipairs(labels) do
        local w = imgui.CalcTextSize(lb).x + 28 * S
        if used > 0 and used + g + w > avail then used = 0
        elseif used > 0 then same(); used = used + g end
        if btn(lb .. '##' .. key .. i, w, 34 * S, sel == i and 'pri' or nil) then pick = i end
        used = used + w
    end
    return pick
end

-- строка «подпись слева — элемент справа» (элемент фиксированной ширины, ровный правый край)
local function row(label, w, fn)
    local avail = imgui.GetContentRegionAvail().x
    local x0 = imgui.GetCursorPosX()
    local tw = imgui.CalcTextSize(label).x
    if tw + w + gap() * 2 > avail then      -- узко: подпись сверху, элемент на всю ширину
        imgui.Text(label)
        imgui.PushItemWidth(-1)
        local r = fn(avail)
        imgui.PopItemWidth()
        return r
    end
    imgui.AlignTextToFramePadding()
    imgui.Text(label)
    imgui.SameLine()
    imgui.SetCursorPosX(x0 + avail - w)
    imgui.PushItemWidth(w)
    local r = fn(w)
    imgui.PopItemWidth()
    return r
end

---------------------------------------------------------------- ПОЛЯ ВВОДА
-- обрезка длинной строки под ширину (с кэшем)
X.tc = {}
function X.trunc(s, maxw)
    local key = s .. '|' .. math.floor(maxw)
    local r = X.tc[key]
    if r then return r end
    local u = U(s)
    if imgui.CalcTextSize(u).x <= maxw then r = u
    else
        local n = #u
        while n > 1 and imgui.CalcTextSize(u:sub(1, n) .. '…').x > maxw do
            n = n - 1
            while n > 1 and u:byte(n) >= 128 and u:byte(n) < 192 do n = n - 1 end
        end
        r = u:sub(1, n) .. '…'
    end
    X.tc[key] = r
    return r
end
-- «ворота» для полей ввода: поле открывается (и показывает клавиатуру) только по осознанному касанию,
-- а не при прокрутке пальцем. Пока не редактируем — рисуем «плашку» с текстом.
function X.gate(key, w, h, preview, hint)
    if X.nodraw then return true end
    local now = os.clock()
    if X.edit == key then
        if now - (X.edit_seen or 0) > 0.5 and (X.edit_age or 0) > 0 then X.edit = nil   -- поле давно не рисовалось
        else
            X.edit_seen = now
            return true
        end
    end
    local S = UIS()
    if not w or w <= 0 then w = imgui.GetContentRegionAvail().x + (w or 0) end
    local p = imgui.GetCursorScreenPos()
    local clicked = imgui.InvisibleButton('##gt' .. key, ImVec2(w, h))
    local hv = imgui.IsItemHovered() or imgui.IsItemActive()
    local ok = pcall(function()
        local dl = imgui.GetWindowDrawList()
        dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(hv and T.frame_hv or T.frame), 9 * S)
        local txt = (preview ~= nil and preview ~= '') and U(preview) or nil
        local col = txt and T.text or T.dim
        txt = txt or (hint and U(hint)) or ''
        local th = imgui.GetTextLineHeight()
        local y = p.y + (h > th * 2 and 8 * S or (h - th) / 2)
        dl:PushClipRect(ImVec2(p.x + 6 * S, p.y), ImVec2(p.x + w - 6 * S, p.y + h), true)
        for line in (txt .. '\n'):gmatch('([^\n]*)\n') do
            if y > p.y + h - th then break end
            dl:AddText(ImVec2(p.x + 10 * S, y), col32(col), line)
            y = y + th + 2 * S
        end
        dl:PopClipRect()
    end)
    if not ok then X.nodraw = true end
    if clicked then X.edit, X.edit_age, X.edit_seen, X.edit_focus = key, 0, now, true end
    return false
end
function X.gate_end(active)
    X.edit_age = (X.edit_age or 0) + 1
    if X.edit_age > 3 and not active then X.edit = nil end
end
-- Однострочное поле t[k]. Показывается плашкой и открывает клавиатуру только по осознанному касанию (X.gate).
local function w_text(label, t, k, size, w, hint)
    size = size or 256
    local key = tkey(t, k) .. 's'
    local c, cur = C[key], t[k] or ''
    if not c then
        c = { buf = imgui.new.char[size](U(cur):sub(1, size - 1)), last = cur }; C[key] = c
    elseif c.last ~= cur then
        ffi.copy(c.buf, U(cur):sub(1, size - 1)); c.last = cur
    end
    local fw = w or math.floor(imgui.GetContentRegionAvail().x * 0.65)
    if not X.gate(key, fw, BH(), (k == 'password') and (('*'):rep(#cur)) or cur, hint) then return false end
    if X.edit_focus then imgui.SetKeyboardFocusHere(); X.edit_focus = false end
    imgui.PushItemWidth(fw)
    local ch
    if hint then ch = imgui.InputTextWithHint(label .. '##' .. key, hint, c.buf, size)
    else ch = imgui.InputText(label .. '##' .. key, c.buf, size) end
    imgui.PopItemWidth()
    if not X.nodraw then X.gate_end(imgui.IsItemActive()) end
    if ch then local v = G(ffi.string(c.buf)); t[k] = v; c.last = v; mark() end
    return ch
end
-- Многострочное поле (то же ограничение на случайное открытие клавиатуры).
local function w_multi(label, t, k, size, h)
    size = size or 1024
    local key = tkey(t, k) .. 'm'
    local c, cur = C[key], t[k] or ''
    if not c then
        c = { buf = imgui.new.char[size](U(cur):sub(1, size - 1)), last = cur }; C[key] = c
    elseif c.last ~= cur then
        ffi.copy(c.buf, U(cur):sub(1, size - 1)); c.last = cur
    end
    if not X.gate(key, -1, h or 80, cur) then return false end
    if X.edit_focus then imgui.SetKeyboardFocusHere(); X.edit_focus = false end
    local ch = imgui.InputTextMultiline(label .. '##' .. key, c.buf, size, ImVec2(-1, h or 80))
    if not X.nodraw then X.gate_end(imgui.IsItemActive()) end
    if ch then local v = G(ffi.string(c.buf)); t[k] = v; c.last = v; mark() end
    return ch
end
-- Числовое поле с ограничением диапазона.
local function w_int(label, t, k, lo, hi, w)
    local key = tkey(t, k) .. 'i'
    local c = C[key]
    if not c then c = { v = imgui.new.int(0), ed = false }; C[key] = c end
    if not c.ed then c.v[0] = tonumber(t[k]) or 0 end
    if not c.ed and not X.gate(key, w or 130 * UIS(), BH(), tostring(t[k] or 0)) then return end
    if X.edit_focus then imgui.SetKeyboardFocusHere(); X.edit_focus = false end
    if w then imgui.PushItemWidth(w) end
    imgui.InputInt(label .. '##' .. key, c.v, 0)
    if w then imgui.PopItemWidth() end
    if not X.nodraw then X.gate_end(imgui.IsItemActive()) end
    if imgui.IsItemActive() then c.ed = true
    elseif c.ed then c.ed = false; t[k] = clamp(c.v[0], lo, hi); mark() end
end
-- Ползунок (на сенсорном экране лучше пресеты X.presets).
local function w_slider(label, t, k, lo, hi, fmt)
    local key = tkey(t, k) .. 'sl'
    local c = C[key]
    if not c then c = imgui.new.float(0); C[key] = c end
    c[0] = tonumber(t[k]) or lo
    if imgui.SliderFloat(label .. '##' .. key, c, lo, hi, fmt or '%.2f') then t[k] = c[0]; mark(); return true end
    return false
end

-- готовые строки настроек
-- Поле с подписью слева (строка «подпись — поле»).
local function field(label, t, k, size, w, hint)
    w = w or math.floor(imgui.GetContentRegionAvail().x * 0.5)
    return row(label, w, function() return w_text('', t, k, size, w, hint) end)
end
-- Число с подписью слева.
local function num(label, t, k, lo, hi, w)
    w = w or 130 * UIS()
    row(label, w, function() w_int('', t, k, lo, hi, w) end)
end
-- Ползунок с подписью слева.
local function slider(label, t, k, lo, hi, fmt, w)
    w = w or 240 * UIS()
    return row(label, w, function() return w_slider('', t, k, lo, hi, fmt) end)
end
-- [-] значение [+]
-- Число кнопками «−» и «+» (удержание повторяет нажатие); для сенсорного экрана удобнее ввода с клавиатуры.
local function stepper(label, t, k, lo, hi, step, unit)
    local S = UIS()
    local total = 230 * S
    row(label, total, function()
        local bs = 44 * S
        local g = gap()
        local v = tonumber(t[k]) or lo
        local key = tkey(t, k)
        pcall(imgui.PushButtonRepeat, true)
        if btn('-##m' .. key, bs, bs) then t[k] = clamp(v - step, lo, hi); mark() end
        pcall(imgui.PopButtonRepeat)
        same()
        imgui.PushStyleColor(imgui.Col.Button, T.frame); imgui.PushStyleColor(imgui.Col.ButtonHovered, T.frame)
        imgui.PushStyleColor(imgui.Col.ButtonActive, T.frame)
        imgui.Button(tostring(v) .. (unit or '') .. '##v' .. key, ImVec2(total - 2 * bs - 2 * g, bs))
        imgui.PopStyleColor(3)
        same()
        pcall(imgui.PushButtonRepeat, true)
        if btn('+##p' .. key, bs, bs) then t[k] = clamp(v + step, lo, hi); mark() end
        pcall(imgui.PopButtonRepeat)
    end)
end

---------------------------------------------------------------- ТРЕКЕР ПРИГЛАШЕНИЙ (отрисовка)
-- Статусы трекера приглашений: цвет и подпись.
local STAT = {
    wait = { 'warn', 'ждём' }, ok = { 'ok', 'вступил' }, no = { 'bad', 'отказ' },
    exp = { 'dim', 'не ответил' }, err = { 'bad', 'нельзя' },
}
-- Подпись статуса записи (для «ждём» — обратный отсчёт 60 секунд).
local function stat_text(e)
    if e.st == 'wait' then return ('ждём %dс'):format(math.max(0, 60 - (os.time() - e.t))) end
    return STAT[e.st][2]
end
-- рисует «чип» с текстом внутри прямоугольника (x1..x2, y1..y2)
local function chip(dl, x1, y1, x2, y2, txt, colv, S)
    local th = imgui.GetTextLineHeight()
    dl:AddRectFilled(ImVec2(x1, y1), ImVec2(x2, y2), col32(alpha(colv, 0.20)), (y2 - y1) / 2)
    local sz = imgui.CalcTextSize(txt)
    dl:AddText(ImVec2(x1 + (x2 - x1 - sz.x) / 2, y1 + (y2 - y1 - th) / 2), col32(colv), txt)
end
-- Строка трекера: ник, ID и цветной чип статуса.
local function track_row(e, w, h)
    local S = UIS()
    local p = imgui.GetCursorScreenPos()
    imgui.Dummy(ImVec2(w, h))
    local txt = stat_text(e)
    local colv = T[STAT[e.st][1]]
    local name = U(e.nick) .. ((e.n or 1) > 1 and ('  x' .. e.n) or '')
    local ok = not X.nodraw and pcall(function()
        local dl = imgui.GetWindowDrawList()
        local th = imgui.GetTextLineHeight()
        dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(T.row), 10 * S)
        dl:AddRectFilled(ImVec2(p.x + 5 * S, p.y + 8 * S), ImVec2(p.x + 8 * S, p.y + h - 8 * S), col32(colv), 2 * S)
        dl:AddText(ImVec2(p.x + 18 * S, p.y + (h - th) / 2), col32(T.text), name)
        local cw = imgui.CalcTextSize(txt).x + 22 * S
        local x2 = p.x + w - 8 * S
        chip(dl, x2 - cw, p.y + (h - th) / 2 - 4 * S, x2, p.y + (h + th) / 2 + 4 * S, txt, colv, S)
    end)
    if not ok then
        X.nodraw = true
        imgui.TextColored(colv, name .. '  —  ' .. txt)
    end
end
-- Список последних приглашений (не больше maxn строк) или подсказка, если пусто.
local function track_list(maxn, empty_hint)
    local S = UIS()
    local w = imgui.GetContentRegionAvail().x
    local shown = 0
    for _, e in ipairs(RT.track) do
        if shown >= maxn then break end
        shown = shown + 1
        track_row(e, w, 36 * S)
    end
    if shown == 0 and empty_hint then dim(empty_hint) end
end

---------------------------------------------------------------- ИГРОКИ РЯДОМ: состояние и массовое приглашение
-- Состояние игрока рядом: member (в семье), bl (чёрный список), wait (ждём ответ), no (недавно отказал), max (лимит попыток), free (можно приглашать).
local function near_state(p)
    if in_family(p.nick) or RT.joined[p.nick] then return 'member' end
    if bl_find(p.nick) then return 'bl' end
    local e = track_find(p.nick)
    if e and e.st == 'wait' and os.time() - e.t < 62 then return 'wait', e end
    if e and e.st == 'no' and os.time() - (e.t2 or e.t) < (tonumber(cfg.invite.refuse_cd) or 300) then return 'no', e end
    if RT.blocked_nick[p.nick] then return 'member' end
    if not RT.can_try(p.nick) then return 'max', e end
    return 'free', e
end
X.nf_n, X.nf_t = 0, -1
-- Сколько игроков рядом можно пригласить (кэш на 0.3 с).
local function near_free()
    local now = os.clock()
    if now - X.nf_t < 0.3 then return X.nf_n end
    X.nf_t = now
    local n = 0
    for _, p in ipairs(RT.nearby) do if near_state(p) == 'free' then n = n + 1 end end
    X.nf_n = n
    return n
end

-- переключатель разделов: кнопки равной ширины на всю строку
function X.seg(labels, sel, key)
    local S = UIS()
    local g = gap()
    local n = #labels
    local w = math.floor((imgui.GetContentRegionAvail().x - g * (n - 1) - 1) / n)
    local pick
    for i, lb in ipairs(labels) do
        if i > 1 then same() end
        if btn(lb .. '##' .. key .. i, w, 40 * S, sel == i and 'pri' or nil) then pick = i end
    end
    return pick
end
-- карточка «название / значение»
function X.stat(id, label, value, colv, cw)
    card('##' .. id, cw, 62 * UIS(), function() dim(label); big(value, colv or T.text, 1.15) end)
end
-- выбор из готовых значений (вместо ползунков: на сенсорном экране ползунок «дёргается»)
function X.presets(label, t, k, vals, key, zero_label)
    local S = UIS()
    imgui.Text(label)
    local cur = tonumber(t[k]) or vals[1]
    local labels, sel = {}, nil
    for i, v in ipairs(vals) do
        labels[i] = (v == 0 and zero_label) or (('%g'):format(v))
        if math.abs(v - cur) < 0.005 then sel = i end
    end
    local pick = chips(labels, sel, key)
    if pick then t[k] = vals[pick]; mark(); return true end
    return false
end
-- прокрутка пальцем: тянем по пустому месту/строке — страница едет; нажатия после перетаскивания гасятся
function X.touch_scroll(S)
    local down = imgui.IsMouseDown(0)
    if not down then
        X.ts, FH_GUARD.block = nil, false
        return
    end
    local mp = imgui.GetIO().MousePos
    if not mp then return end
    if X.ts == nil then
        local ok, wp, ws = pcall(function() return imgui.GetWindowPos(), imgui.GetWindowSize() end)
        local inside = ok and imgui.IsWindowHovered() and mp.x < wp.x + ws.x - 22 * S
        if not inside then X.ts = false; return end
        X.ts = { x = mp.x, y = mp.y, ly = mp.y, moved = false }
        return
    end
    local ts = X.ts
    if not ts then return end
    if not ts.moved and math.abs(mp.y - ts.y) > 9 * S then ts.moved = true; FH_GUARD.block = true end
    if ts.moved then
        local d = ts.ly - mp.y
        if d ~= 0 then pcall(function() imgui.SetScrollY(imgui.GetScrollY() + d) end) end
    end
    ts.ly = mp.y
end

---------------------------------------------------------------- СТРАНИЦЫ (каждая — отдельный do-блок, чтобы не раздувать число локальных переменных)
local PAGES = {}     -- { название, { {подвкладка, функция}, ... } }

---- ОБЗОР
do
    local function stat_card(id, label, value, colv, cw)
        local S = UIS()
        card('##st' .. id, cw, 62 * S, function()
            dim(label)
            big(value, colv or T.text, 1.15)
        end)
    end

    local function page(S)
        local me = L(my_nick()); L_roll(me)
        local w_ = track_counts()
        local cw = colw(4)
        stat_card(1, 'Онлайн в семье', tostring(fm.online_n), T.text, cw); same()
        stat_card(2, 'Мои инвайты сегодня', tostring(me.day or 0), T.accent, cw); same()
        stat_card(3, 'Ждут ответа', tostring(w_), T.warn, cw); same()
        stat_card(4, 'Вступили за сессию', tostring(RT.trk_ok), T.ok, cw)

        hdr('Быстрые действия')
        local bw = colw(4)
        if btn(('Рядом (%d)##qa1'):format(near_free()), bw, 0, 'pri') then W.pick[0] = true; W.main[0] = false end
        same()
        if btn('Обновить онлайн##qa2', bw, 0) then fm_request() end
        same()
        if btn('Спавн 30 с##qa3', bw, 0) then A.spawn(30) end
        same()
        if btn('Спавн сейчас##qa4', bw, 0) then q_push('/famspawn') end

        hdr('Приглашения')
        track_list(6, 'Пока никого не приглашали. Статус каждого приглашения виден здесь и на экране.')
        dim(('Вступили: %d   Отказались: %d   (за сессию)'):format(RT.trk_ok, RT.trk_no))

        hdr('Автоматика')
        local half = colw(2)
        local hh = 4 * (BH() + 8 * S) + 6 * S
        child('##hl', half, hh, false, function()
            toggle('Авто-инвайт рядом', cfg.invite, 'auto_on')
            toggle('Инвайт по слову в чате', cfg.invite, 'kw_on')
            toggle('Приветствие новичков', cfg.welcome, 'on')
            toggle('Автоматический /time', cfg.invite, 'time_on')
        end)
        same()
        child('##hr', half, hh, false, function()
            toggle('Поздравление с уровнем', cfg.level, 'on')
            toggle('Благодарность за квесты', cfg.quest, 'on')
            toggle('Авто-мут: оскорбления', cfg.mod, 'insults')
            toggle('Авто-мут: спам и флуд', cfg.mod, 'spam')
        end)

        hdr('Последние события')
        if #journal == 0 then dim('Пока пусто') end
        for i = 1, math.min(6, #journal) do
            local e = journal[i]
            dim(os.date('%H:%M', e.t) .. '   ' .. U(e.n) .. ': ' .. U(e.m))
        end
    end
    PAGES[1] = { 'Обзор', { { '', page } } }
end

---- НАБОР
do
    local function status(S)
        local w_, ok_, no_, ex_ = track_counts()
        hdr('Статус приглашений')
        track_list(12, 'Пока пусто. Здесь видно, кто вступил, кто отказался, а кто не ответил.')
        dim(('Сейчас: ждём %d, вступили %d, отказ %d, не ответили %d.  За сессию: вступили %d, отказались %d.')
            :format(w_, ok_, no_, ex_, RT.trk_ok, RT.trk_no))

        hdr('Рейтинг приглашений')
        local rows = {}
        for nick, e in pairs(cfg.ledger) do if (e.inv or 0) > 0 then L_roll(e); rows[#rows + 1] = { nick = nick, e = e } end end
        table.sort(rows, function(a, b) return a.e.inv > b.e.inv end)
        if #rows == 0 then dim('Пока нет данных. Считаем по новостям семьи.') end
        for i, r in ipairs(rows) do
            if i > 25 then break end
            imgui.Text(('%d.  %s'):format(i, U(r.nick)))
            same(); dim(('сегодня %d  |  неделя %d  |  месяц %d  |  всего %d'):format(r.e.day or 0, r.e.week or 0, r.e.month or 0, r.e.inv))
        end
    end

    local function auto(S)
        hdr('Авто-инвайт рядом')
        toggle('Включить (быстрый, только /faminvite)', cfg.invite, 'auto_on')
        stepper('Радиус, м', cfg.invite, 'radius', 1, 50, 1)
        stepper('Пауза между приглашениями', cfg.invite, 'delay', 2, 60, 1, ' с')
        stepper('Повторить тому же через', cfg.invite, 'repeat_sec', 30, 300, 5, ' с')
        stepper('Макс. приглашений одному игроку', cfg.invite, 'max_tries', 1, 10, 1)
        stepper('Не звать после отказа', cfg.invite, 'refuse_cd', 0, 3600, 30, ' с')
        dimw('Предложение действует 60 секунд, поэтому тому же игроку приглашение уходит снова через 61 с. Не приглашаем: участников семьи, игроков из ЧС и тех, кому сервер уже отказал.')

        hdr('Инвайт по ключевым словам')
        toggle('Включить', cfg.invite, 'kw_on')
        imgui.Text('Слова (по одному в строке):')
        RT.kwp = RT.kwp or { t = table.concat(cfg.invite.kw, '\n') }
        if w_multi('##kw', RT.kwp, 't', 2048, 100 * S) then cfg.invite.kw = split_lines(RT.kwp.t); mark() end
        dim('Совпадение по целым словам: «инв» не сработает на «инвалид».')
    end

    local function after(S)
        hdr('После принятия приглашения')
        toggle('Автоматически вводить /time', cfg.invite, 'time_on')
        toggle('Приветствие только для моих новичков', cfg.welcome, 'only_mine')
        toggle('Мой персонаж женский', cfg.me, 'female')
        dimw('Срабатывает по личному сообщению «принял ваше предложение» — у каждого зама только на его собственные инвайты. По умолчанию отправляется только /time, без сообщений в чат.')
        if imgui.CollapsingHeader('Свой текст после принятия (по строке на команду)') then
            w_multi('##tm', cfg.invite, 'time_text', 1024, 80 * S)
            dim('Можно добавить /me и /do. {g:муж|жен} — выбор по полу, {get_time} — время.')
        end

        hdr('РП-приглашение (кнопка в меню игрока)')
        stepper('Пауза между строками', cfg.invite, 'rp_delay', 1, 10, 1, ' с')
        w_multi('##rp', cfg.invite, 'rp', 2048, 120 * S)
        dim('Переменные: {arg_id} {get_ru_nick} {my_name} {my_rank} {family_name}')
    end
    PAGES[2] = { 'Набор', { { 'Статус', status }, { 'Авто-инвайт', auto }, { 'После принятия', after } } }
end

---- СЕМЬЯ
do
    local function online(S)
        local g = gap()
        local bw = 170 * S
        local fw = imgui.GetContentRegionAvail().x - bw - g
        w_text('', UI.f_online, 't', 64, fw, 'Поиск по нику')
        same()
        if btn('Обновить онлайн##m', bw, 0, 'pri') then fm_request() end
        dim('Онлайн: ' .. fm.online_n .. '. Нажмите на участника — откроется меню действий.')
        local flt = lower1251(UI.f_online.t or '')

        local nowc = os.clock()
        local list = X.ol_list
        if not list or nowc - (X.ol_t or 0) > 0.7 then
            list = {}
            for nick, e in pairs(fm.online) do list[#list + 1] = { nick = nick, rank = e.rank or 0, id = e.id } end
            table.sort(list, function(a, b) if a.rank ~= b.rank then return a.rank > b.rank end return a.nick < b.nick end)
            X.ol_list, X.ol_t = list, nowc
        end
        imgui.Spacing()
        if #list == 0 then dim('Список пуст — нажмите «Обновить онлайн».') end
        for i, m in ipairs(list) do
            if flt == '' or lower1251(m.nick):find(flt, 1, true) then
                local inbl = bl_find(m.nick)
                local left = ('[%d]  %s'):format(m.rank, U(m.nick)) .. (inbl and '   ЧС' or '')
                if list_row('on' .. i, left, m.id and ('ID ' .. m.id) or '', inbl and T.bad or nil) then open_player(m.nick) end
            end
        end
    end

    local function offline(S)
        hdr('Оффлайн и чистка неактива')
        dimw('Список оффлайн-участников скрипт собирает, когда вы открываете его в /fammenu.')
        if btn('Открыть /fammenu##m', 220 * S, 0) then q_push('/fammenu') end
        imgui.Spacing()
        num('Неактив от (дней)', cfg, 'off_days', 1, 365)
        local days = cfg.off_days or 7
        local inact = {}
        for nick, d in pairs(fm.offline) do if d >= days then inact[#inact + 1] = { nick = nick, d = d } end end
        table.sort(inact, function(a, b) return a.d > b.d end)
        imgui.Text('Неактивных: ' .. #inact .. (fm.off_updated > 0 and ('  (список от ' .. fmt_time(fm.off_updated) .. ')') or ''))
        if #inact > 0 then
            confirm_btn('Кикнуть всех неактивных (' .. #inact .. ')', 'offkick_all', -1, 0, function()
                for _, m in ipairs(inact) do q_push('/famoffkick ' .. m.nick, 1.5) end
                jadd('kick', my_nick(), G('массовая чистка неактива: ') .. #inact)
            end)
        end
        imgui.Spacing()
        for i, m in ipairs(inact) do
            if i > 60 then dim('...и ещё ' .. (#inact - 60)); break end
            if list_row('of' .. i, U(m.nick), m.d .. ' дн.') then open_player(m.nick) end
        end
    end

    local function ranks(S)
        hdr('Названия рангов')
        toggle('Ставить /famtag при смене ранга через скрипт', cfg, 'auto_tag')
        imgui.Spacing()
        for i = 1, 10 do
            local tmp = C['rk' .. i] or {}
            C['rk' .. i] = tmp
            tmp.v = cfg.ranks[i] or ''
            if field('Ранг ' .. i, tmp, 'v', 64, 260 * S) then cfg.ranks[i] = tmp.v end
        end
    end

    local function blacklist(S)
        hdr('Чёрный список')
        toggle('Сообщать в /fam, когда игрок из ЧС вступил', cfg, 'bl_fam')
        imgui.Spacing()
        field('Ник', UI.f_bl, 'name', 40, 240 * S, 'Nick_Name')
        field('Причина', UI.f_bl, 'reason', 100, 300 * S)
        if btn('Добавить в ЧС##bl', -1, 0, 'pri') then
            A.bl_add(trim(UI.f_bl.name), trim(UI.f_bl.reason)); UI.f_bl.name = ''; UI.f_bl.reason = ''
        end
        imgui.Spacing()
        if #cfg.blacklist == 0 then dim('Список пуст.') end
        for i, b in ipairs(cfg.blacklist) do
            card('##bl' .. i, -1, 74 * S, function()
                imgui.TextColored(T.text, U(b.name))
                same(); dim((b.reason ~= '' and U(b.reason) or 'без причины') .. (b.date and ('  (' .. b.date .. ')') or ''))
                if btn('Убрать##bld' .. i, 140 * S, 32 * S, 'bad') then table.remove(cfg.blacklist, i); mark() end
            end)
        end
    end
    local function info(S)
        local f = RT.fam
        if btn('Обновить данные семьи##fi', -1, 0, 'pri') then RT.fam_request() end
        if not f then
            dimw('Данных пока нет. Нажмите «Обновить»: скрипт отправит /fammenu и заберёт данные из ответа сервера (меню семьи откроется как обычно — просто закройте его).')
            return
        end
        dim('Обновлено: ' .. os.date('%H:%M:%S', RT.fam_t))
        local cw = colw(4)
        local function row(items)
            for i, it in ipairs(items) do
                if i > 1 then same() end
                X.stat('fi' .. it[1], it[1], it[2], it[3], cw)
            end
        end
        row({ { 'Уровень', tostring(f.level), T.accent }, { 'Репутация', money(f.reputation) }, { 'Склад', '$' .. money(f.money), T.ok }, { 'Монеты', money(f.coins), T.warn } })
        row({ { 'Депозит', f.deposit .. '%' }, { 'PayDay (реп.)', money(f.payDay) }, { 'Опыт', f.currentExp .. ' / ' .. f.totalExp }, { 'Альянс', f.aliance ~= '' and U(f.aliance) or '—' } })
        local cw2 = colw(2)
        X.stat('fiflag', 'Флаг', f.flag ~= '' and U(f.flag) or '—', T.text, cw2); same()
        X.stat('fiapart', 'Квартира', f.apart ~= '' and U(f.apart) or '—', T.text, cw2)
        if f.message ~= '' then hdr('Описание'); imgui.TextWrapped(U(f.message)) end
        if #f.leaders > 0 then
            hdr('Совет семьи')
            for _, l in ipairs(f.leaders) do
                imgui.TextColored(l.online and T.ok or T.dim, l.online and 'в сети ' or 'не в сети ')
                same(); dim(U(l.role) .. ':'); same(); imgui.TextColored(T.accent, U(l.name))
            end
        end
    end
    PAGES[3] = { 'Семья', { { 'Онлайн', online }, { 'Оффлайн', offline }, { 'Ранги', ranks }, { 'ЧС', blacklist }, { 'Инфо', info } } }
end

---- ИНСТРУМЕНТЫ (быстрые действия над игроком и семьёй)
do
    local QA = { id = '', reason = '', tag = '', nick = '', min = 30, rank = 1, ann = '' }
    local function qid() return tonumber(QA.id) end
    local function qnick()
        local id = qid()
        if id and sampIsPlayerConnected(id) then return sampGetPlayerNickname(id) end
    end
    local function need_id()
        local id, n = qid(), qnick()
        if not id or not n then say(G('{FF6666}Укажите ID игрока (можно выбрать из списка «Рядом» выше).')); return nil end
        return id, n
    end
    local function player(S)
        hdr('Игрок')
        local near = RT.nearby
        if #near > 0 then
            dim('Рядом (нажмите, чтобы выбрать):')
            local g = gap()
            local x0, maxw = imgui.GetCursorPosX(), imgui.GetContentRegionAvail().x
            for i = 1, math.min(#near, 10) do
                local p = near[i]
                local lb = U(p.nick) .. ' [' .. p.id .. ']'
                local w = imgui.CalcTextSize(lb).x + 28 * S
                if i > 1 then
                    if imgui.GetCursorPosX() - x0 + g + w <= maxw then same() end
                end
                if btn(lb .. '##qn' .. i, w, 0, tonumber(QA.id) == p.id and 'pri' or nil) then QA.id = tostring(p.id) end
            end
        else
            dim('Рядом никого нет — введите ID вручную.')
        end
        field('ID игрока', QA, 'id', 6, 120 * S)
        local n = qnick()
        if n then imgui.TextColored(T.accent, U(n) .. '  [' .. QA.id .. ']') else dim('Игрок не выбран') end

        hdr('Приглашение')
        local bw = colw(2)
        if btn('РП-инвайт##qa1', bw, 0, 'pri') then local id = need_id(); if id then A.invite_rp(id) end end
        same()
        if btn('Быстрый инвайт##qa2', bw, 0) then local id = need_id(); if id then A.invite_quick(id) end end

        hdr('Мут')
        X.presets('Минут', QA, 'min', { 5, 15, 30, 60, 120, 360 }, 'qm')
        field('Причина', QA, 'reason', 96, 320 * S, 'для мута, выговора и кика')
        if btn('Мут##qa3', bw, 0, 'bad') then local id, nn = need_id(); if id then A.mute(nn, QA.min, QA.reason) end end
        same()
        if btn('Размут##qa4', bw, 0, 'ok') then local id, nn = need_id(); if id then A.unmute(nn) end end

        hdr('Ранг и тег')
        stepper('Ранг', QA, 'rank', 1, 10, 1)
        if btn('Выдать ранг##qa5', -1, 0, 'pri') then local id, nn = need_id(); if id then A.set_rank(nn, QA.rank) end end
        field('Тег', QA, 'tag', 32, 220 * S)
        if btn('Поставить тег##qa6', bw, 0) then local id, nn = need_id(); if id then A.tag(nn, QA.tag) end end
        same()
        if btn('Снять тег##qa7', bw, 0) then local id = need_id(); if id then A.untag(id) end end

        hdr('Выговор и заместитель')
        if btn('Выговор##qa8', bw, 0, 'bad') then local id, nn = need_id(); if id then A.warn(nn, QA.reason) end end
        same()
        if btn('Снять выговор##qa9', bw, 0) then local id, nn = need_id(); if id then A.unwarn(nn) end end
        if btn('Назначить зама##qa10', bw, 0) then local id = need_id(); if id then A.zam(id, true) end end
        same()
        if btn('Снять зама##qa11', bw, 0) then local id = need_id(); if id then A.zam(id, false) end end
        confirm_btn('Исключить из семьи', 'qkick', -1, 0, function()
            local id, nn = need_id(); if id then A.kick(nn, QA.reason) end
        end)

        hdr('Игрок не в сети')
        field('Ник', QA, 'nick', 32, 260 * S, 'Nick_Name')
        confirm_btn('Кик оффлайн', 'qoff', bw, 0, function()
            local nk = trim(QA.nick); if nk ~= '' then q_push('/famoffkick ' .. nk) end
        end)
        same()
        if btn('В чёрный список##qa12', bw, 0) then A.bl_add(trim(QA.nick), QA.reason) end
    end
    local function family(S)
        hdr('Семейный транспорт')
        stepper('Предупредить за', cfg, 'spawn_delay', 5, 300, 5, ' с')
        local bw = colw(2)
        if btn('Спавн с отсчётом##fs1', bw, 0, 'pri') then A.spawn(cfg.spawn_delay) end
        same()
        if btn('Спавн сейчас##fs2', bw, 0) then q_push('/famspawn') end
        hdr('Объявление в /fam')
        field('Текст', QA, 'ann', 128, 420 * S)
        if btn('Отправить в /fam##fs3', -1, 0, 'pri') then
            local t = trim(QA.ann); if t ~= '' then q_push('/fam ' .. t) end
        end
        hdr('Быстрые команды')
        local b3 = colw(3)
        if btn('Меню семьи##fs4', b3, 0) then q_push('/fammenu') end
        same()
        if btn('Обновить онлайн##fs5', b3, 0) then fm_request() end
        same()
        if btn('Остановить всё##fs6', b3, 0, 'bad') then q_stop() end
    end
    PAGES[4] = { 'Инструменты', { { 'Игрок', player }, { 'Семья', family } } }
end

---- АВТОМАТИЗАЦИЯ
do
    local function variants_editor(sec, id, S)
        toggle('Включено', sec, 'on')
        toggle('Писать в /fam', sec, 'fam')
        for i, v in ipairs(sec.v) do
            imgui.Spacing()
            imgui.TextColored(T.accent, 'Вариант ' .. i)
            same(); dim('(чередуются по кругу)')
            stepper('Пауза между строками', v, 'd', 1, 15, 1, ' с')
            w_multi('##v' .. i, v, 't', 1024, 70 * S)
            if btn('Удалить вариант ' .. i .. '##' .. id .. i, 200 * S, 32 * S, 'bad') then table.remove(sec.v, i); mark(); break end
        end
        imgui.Spacing()
        if btn('+ Вариант##' .. id, -1, 0, 'pri') then table.insert(sec.v, { d = 1.5, t = '' }); mark() end
    end

    local function greet(S)
        if imgui.CollapsingHeader('Новый участник — приветствие') then variants_editor(cfg.welcome, 'w', S) end
        if imgui.CollapsingHeader('Новый уровень — поздравление') then
            variants_editor(cfg.level, 'l', S)
            stepper('Собирать ники', cfg.level, 'window', 1, 20, 1, ' с')
            imgui.Text('Если уровень повысили 3+ человека — одно общее сообщение (по одному в строке, {names}):')
            w_multi('##many', cfg.level, 'many', 1024, 90 * S)
        end
        if imgui.CollapsingHeader('Задание выполнено — благодарность') then variants_editor(cfg.quest, 'q', S) end
        imgui.Spacing()
        dim('Переменные: {player_name} (имя по-русски) {nick} {my_name} {my_rank} {family_name}')
    end

    local function moder(S)
        hdr('Авто-модерация чата семьи')
        toggle('Оскорбления и мат', cfg.mod, 'insults')
        toggle('Спам (3 одинаковых сообщения)', cfg.mod, 'spam')
        toggle('Флуд', cfg.mod, 'flood')
        toggle('Только уведомлять меня (без мута)', cfg.mod, 'notify_only')
        imgui.Spacing()
        stepper('Мут за оскорбления', cfg.mod, 't_insults', 1, 1440, 5, ' мин')
        stepper('Мут за спам', cfg.mod, 't_spam', 1, 1440, 5, ' мин')
        stepper('Мут за флуд', cfg.mod, 't_flood', 1, 1440, 5, ' мин')
        stepper('Флуд: сообщений', cfg.mod, 'flood_n', 2, 30, 1)
        stepper('…за', cfg.mod, 'flood_sec', 3, 120, 1, ' с')
        stepper('Лимит автомутов в минуту', cfg.mod, 'max_per_min', 1, 20, 1)
        dimw('Не мутим игроков с рангом не ниже вашего (если ранг известен из списка онлайн) и повторно в течение 5 минут. Режим «только уведомлять» — для проверки.')
    end

    local function piar(S)
        hdr('Авто-пиар')
        toggle('Включить авто-пиар', cfg.pr, 'on')
        dimw('Сообщения уходят по кругу, сверху вниз. Если у пункта или канала ещё идёт КД — он пропускается и отправится в следующий круг.')
        imgui.Spacing()
        hdr('Сообщения')
        local items = cfg.pr.items
        local g = gap()
        local ew = 96 * S
        for i, it in ipairs(items) do
            local tw = imgui.GetContentRegionAvail().x - ew - g
            toggle(X.trunc(it.t, tw - 90 * S), it, 'on', tw, 'pr' .. i)
            same()
            if btn((X.pr_open == it and 'Свернуть' or 'Изменить') .. '##pe' .. i, ew, BH()) then
                X.pr_open = (X.pr_open ~= it) and it or nil; X.edit = nil
            end
            if X.pr_open == it then
                card('##pc' .. i, 0, 232 * S, function()
                    field('Текст', it, 't', 256, imgui.GetContentRegionAvail().x - 140 * S)
                    stepper('КД повтора этого сообщения', it, 'cd', 0, 3600, 10, ' с')
                    stepper('Пауза после отправки', it, 'gap', 2, 300, 1, ' с')
                    local bw4 = colw(4)
                    if btn('Сейчас##ps' .. i, bw4, 0, 'ok') then q_lines(it.t, 1.0, nil) end
                    same()
                    if btn('Выше##pu' .. i, bw4, 0) and i > 1 then items[i], items[i - 1] = items[i - 1], items[i]; mark() end
                    same()
                    if btn('Ниже##pd2' .. i, bw4, 0) and i < #items then items[i], items[i + 1] = items[i + 1], items[i]; mark() end
                    same()
                    if btn('Удалить##px' .. i, bw4, 0, 'bad') then table.remove(items, i); X.pr_open = nil; mark() end
                end)
            end
        end
        if btn('+ Добавить сообщение', -1, 0, 'pri') then
            items[#items + 1] = { on = true, cd = 0, gap = 7, t = G('/fam ') }; X.pr_open = items[#items]; mark()
        end
        imgui.Spacing()
        hdr('Общее')
        stepper('Случайная добавка к паузе до', cfg.pr, 'jit', 0, 30, 1, ' с')
        stepper('Общий КД /vr', cfg.pr, 'cd_vr', 30, 600, 1, ' с')
        stepper('Общий КД /al', cfg.pr, 'cd_al', 30, 600, 1, ' с')
        stepper('Общий КД /s', cfg.pr, 'cd_s', 5, 600, 5, ' с')
        local bw2 = colw(2)
        if btn('Начать круг заново##prr', bw2, 0) then RT.pr.pi = 1; RT.pr.last = {}; RT.pr.lastch = {}; RT.pr.next_t = 0 end
        same()
        if btn('Вернуть стандартные##prd', bw2, 0) then cfg.pr.items = defaults().pr.items; X.pr_open = nil; mark() end
        dim(('Отправлено за сессию: %d.  Команда: /fpr — вкл/выкл.'):format(RT.pr.n))
        if RT.pr.last_text then dimw('Последнее: ' .. U(RT.pr.last_text)) end
        hdr('Шаблоны (ручной запуск)')
        for i, p in ipairs(cfg.piar) do
            imgui.PushStyleColor(imgui.Col.Text, p.on and T.text or T.dim)
            local open = imgui.CollapsingHeader(U(p.name ~= '' and p.name or ('Шаблон ' .. i)) .. '##ph' .. i)
            imgui.PopStyleColor()
            if open then
                field('Название', p, 'name', 64, 260 * S)
                toggle('Включён', p, 'on')
                toggle('Авто-повтор', p, 'auto')
                stepper('Каждые', p, 'every', 30, 86400, 30, ' с')
                stepper('+ случайно до', p, 'jitter', 0, 3600, 10, ' с')
                stepper('Пауза между строками', p, 'd', 1, 15, 1, ' с')
                w_multi('##pt' .. i, p, 't', 2048, 100 * S)
                local bw = colw(2)
                if btn('Запустить##pr' .. i, bw, 0, 'ok') then piar_run(p) end
                same()
                if btn('Удалить##pd' .. i, bw, 0, 'bad') then table.remove(cfg.piar, i); mark(); break end
                imgui.Spacing()
            end
        end
        imgui.Spacing()
        if btn('+ Шаблон пиара', -1, 0, 'pri') then
            table.insert(cfg.piar, { name = G('Новый шаблон'), on = true, auto = false, every = 300, jitter = 60, d = 1.5, t = '/s ' })
            mark()
        end
        dimw('Авто-повтор не запускается, пока идёт другая отыгровка. Команда: /fp [номер].')
    end

    local MODES = { 'none', 'id', 'text', 'id_text' }
    local MODE_LABEL = { none = 'без аргумента', id = '[ID]', text = '[текст]', id_text = '[ID] [текст]' }
    local function binder(S)
        dimw('Команды-отыгровки. Пункты «в меню игрока» появляются в окне действий (/fi ID).')
        for i, b in ipairs(cfg.binder) do
            local title = (b.cmd ~= '' and ('/' .. U(b.cmd)) or '(только меню)') .. '   ' .. U(b.desc or '')
            imgui.PushStyleColor(imgui.Col.Text, b.on and T.text or T.dim)
            local open = imgui.CollapsingHeader(title .. '##bh' .. i)
            imgui.PopStyleColor()
            if open then
                field('Команда (без /, после перезагрузки)', b, 'cmd', 32, 200 * S)
                field('Описание', b, 'desc', 64, 260 * S)
                row('Аргумент', 190 * S, function()
                    if btn(MODE_LABEL[b.arg or 'none'] .. '##ba' .. i, -1, 34 * S) then
                        local idx = 1
                        for k, m in ipairs(MODES) do if m == b.arg then idx = k end end
                        b.arg = MODES[idx % #MODES + 1]
                        if b.arg == 'none' then b.menu = false end
                        mark()
                    end
                end)
                stepper('Пауза между строками', b, 'd', 1, 15, 1, ' с')
                toggle('Включена', b, 'on')
                if (b.arg or 'none') == 'id' then toggle('Показывать в меню игрока', b, 'menu') end
                w_multi('##bt' .. i, b, 't', 2048, 100 * S)
                if btn('Удалить##bd' .. i, 180 * S, 34 * S, 'bad') then table.remove(cfg.binder, i); mark(); break end
                imgui.Spacing()
            end
        end
        imgui.Spacing()
        if btn('+ Отыгровка', -1, 0, 'pri') then
            table.insert(cfg.binder, { cmd = '', desc = G('Новая'), arg = 'id', d = 1.5, on = true, menu = true, t = '' })
            mark()
        end
        imgui.Spacing()
        dim('Переменные: {arg_id} {get_ru_nick} {get_ru_name} {get_rp_nick} {get_nick} {arg} {arg2}')
        dim('{my_name} {my_rank} {my_id} {my_nick} {family_name} {family_tag} {get_time} {get_date}')
        dim('Каждая строка — отдельное сообщение/команда в чат.')
    end
    PAGES[5] = { 'Авто', { { 'Приветствия', greet }, { 'Модерация', moder }, { 'Пиар', piar }, { 'Биндер', binder } } }
end

---- ЖУРНАЛ
do
    local KINDS = { { 'Все', nil }, { 'Вход', 'join' }, { 'Инвайты', 'invite' }, { 'Выход/кик', 'leave', 'kick' },
                    { 'Муты', 'mute' }, { 'Ранги', 'rank' }, { 'Уровни', 'level' }, { 'Склад', 'bank' }, { 'Квесты', 'quest' } }
    local function kcol(k)
        local m = { join = T.ok, invite = T.accent, leave = T.warn, kick = T.bad, mute = T.warn,
                    rank = T.accent, level = T.warn, bank = T.ok, quest = T.accent }
        return m[k] or T.dim
    end
    local function page(S)
        local labels = {}
        for i, k in ipairs(KINDS) do labels[i] = k[1] end
        local pk = chips(labels, UI.jfilter + 1, 'jf')
        if pk then UI.jfilter = pk - 1 end
        imgui.Spacing()
        w_text('', UI.f_journal, 't', 64, -1, 'Поиск по журналу')
        local flt = lower1251(UI.f_journal.t or '')
        local kind = KINDS[UI.jfilter + 1]
        imgui.Spacing()
        local jk = flt .. '|' .. tostring(UI.jfilter) .. '|' .. #journal .. '|' .. tostring(journal[#journal] and journal[#journal].t)
        if X.j_key ~= jk or os.clock() - (X.j_t or 0) > 2 then
            local res = {}
            for _, e in ipairs(journal) do
                local ok = true
                if kind and kind[2] then ok = (e.k == kind[2]) or (kind[3] and e.k == kind[3]) end
                if ok and flt ~= '' then ok = lower1251(e.n .. ' ' .. e.m):find(flt, 1, true) ~= nil end
                if ok then res[#res + 1] = e end
            end
            X.j_key, X.j_t, X.j_res = jk, os.clock(), res
            X.j_lim = 40
        end
        local res = X.j_res
        local shown = #res
        local lim = X.j_lim or 40
        for i = 1, math.min(shown, lim) do
            local e = res[i]
            imgui.PushStyleColor(imgui.Col.Text, kcol(e.k))
            imgui.TextWrapped(fmt_time(e.t) .. '   ' .. U(e.n) .. ': ' .. U(e.m))
            imgui.PopStyleColor()
        end
        if shown == 0 then dim('Нет записей.') end
        if shown > lim then
            if btn(('Показать ещё (%d из %d)##jmore'):format(lim, shown), -1, 0) then X.j_lim = lim + 40 end
        end
        imgui.Spacing()
        confirm_btn('Очистить журнал', 'jclear', -1, 0, function() journal = {}; dirty_log = true end)
    end
    PAGES[6] = { 'Журнал', { { '', page } } }
end

---- НАСТРОЙКИ
do
    local function swatch(i, w, h)
        local S = UIS()
        local sel = acc_index() == i
        local lt = cfg.ui.light and true or false
        local cc = ACC[i][lt and 3 or 2]
        local colv = ImVec4(cc[1], cc[2], cc[3], 1)
        if X.nodraw then return btn(ACC[i][1] .. '##sw' .. i, w, h, colv) end
        local p = imgui.GetCursorScreenPos()
        local clicked = imgui.InvisibleButton('##sw' .. i, ImVec2(w, h))
        local ok = pcall(function()
            local dl = imgui.GetWindowDrawList()
            if sel then
                dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(T.text), 10 * S)
                dl:AddRectFilled(ImVec2(p.x + 3 * S, p.y + 3 * S), ImVec2(p.x + w - 3 * S, p.y + h - 3 * S), col32(colv), 8 * S)
            else
                dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(colv), 10 * S)
            end
            local sz = imgui.CalcTextSize(ACC[i][1])
            local th = imgui.GetTextLineHeight()
            dl:AddText(ImVec2(p.x + (w - sz.x) / 2, p.y + (h - th) / 2), col32(T.on), ACC[i][1])
        end)
        if not ok then X.nodraw = true end
        return clicked
    end

    local function profile(S)
        hdr('Профиль')
        field('Название семьи', cfg.me, 'family', 64, 260 * S)
        field('Моё РП-имя', cfg.me, 'name', 64, 260 * S)
        stepper('Мой ранг', cfg.me, 'rank', 1, 10, 1)
        dim('Ранг: ' .. U(cfg.ranks[tonumber(cfg.me.rank) or 1] or ''))
        toggle('Мой персонаж женский', cfg.me, 'female')
        imgui.Spacing()
        imgui.Text('Ник: ' .. U(my_nick()) .. '    ID: ' .. my_id())
        if my_id() < 0 or my_nick() == '' then field('Мой ник (если не определился)', cfg.me, 'nick', 40, 260 * S) end
        if btn('Определить ник, ID и пол (/stats)##me', -1, 0) then RT.stats_req = os.clock() + 12; q_push('/stats') end
    end

    local function look(S)
        hdr('Тема')
        local pk = chips({ 'Чёрная', 'Светлая' }, cfg.ui.light and 2 or 1, 'th')
        if pk then cfg.ui.light = (pk == 2); mark(); apply_theme() end
        imgui.Spacing()
        hdr('Цвет акцента')
        local g = gap()
        local per = 3
        local bw = math.floor((imgui.GetContentRegionAvail().x - g * (per - 1) - 1) / per)
        for i = 1, #ACC do
            if i % per ~= 1 then same() end
            if swatch(i, bw, 40 * S) then cfg.ui.acc = i; mark(); apply_theme() end
        end
        imgui.Spacing()
        hdr('Размер и прозрачность')
        if X.presets('Масштаб интерфейса', cfg.ui, 'scale', { 0, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 2.0 }, 'sc', 'Авто') then apply_theme() end
        dim('Авто — по экрану. Шрифт меняется после перезагрузки скрипта.')
        if X.presets('Прозрачность окна', cfg.ui, 'alpha', { 0.6, 0.75, 0.85, 0.96, 1.0 }, 'al') then apply_theme() end
    end

    local function screen(S)
        hdr('Панель FH на экране')
        toggle('Показывать панель (FH, Рядом, Авто, СТОП)', cfg.ui, 'fb')
        toggle('Кнопка быстрого авто-инвайта', cfg.ui, 'dock_auto')
        X.presets('Размер кнопок', cfg.ui, 'fb_size', { 0.7, 0.85, 1.0, 1.25, 1.5, 2.0 }, 'fs')
        stepper('Радиус списка «Рядом»', cfg.ui, 'radius', 3, 100, 1, ' м')
        dim('Панель двигается перетаскиванием кнопки FH, касание FH открывает меню.')

        hdr('Плашка статуса приглашений')
        toggle('Показывать (вступил / отказ / ждём)', cfg.ui, 'tr_on')
        stepper('Строк в плашке', cfg.ui, 'tr_n', 2, 10, 1)
        if btn('Переместить плашку##tre', -1, 0, 'pri') then UI.tr_edit = true; W.main[0] = false end
        dim('Меню закроется, плашку можно перетащить пальцем, затем нажать «Готово».')
    end

    local function misc(S)
        hdr('Чат')
        toggle('Автоформат чата (заглавная буква и точка)', cfg, 'chat_fmt')
        stepper('Задержка спавна по умолчанию', cfg, 'spawn_delay', 5, 300, 5, ' с')

        hdr('Диагностика')
        toggle('Отладка: показывать диалоги и сообщения семьи', RT, 'debug')
        if btn('Сохранить дамп в файл##dump', -1, 0) then do_dump() end
        dim('Дамп: config/FamilyHelper/debug_dump.txt — пришлите его, чтобы поправить паттерны.')

        hdr('Скрипт')
        local b3 = colw(3)
        if btn('Сохранить##sv', b3, 0, 'ok') then save_cfg(); save_journal(); sayu('Сохранено.') end
        same()
        if btn('Перезагрузить##rl', b3, 0, 'pri') then save_cfg(); thisScript():reload() end
        same()
        if btn('Выгрузить##un', b3, 0, 'bad') then save_cfg(); thisScript():unload() end
        imgui.Spacing()
        confirm_btn('Сбросить все настройки', 'reset_all', -1, 0, function()
            cfg = defaults(); save_cfg(); thisScript():reload()
        end)

        hdr('Команды')
        for _, r in ipairs({
            { '/fh', 'главное меню' }, { '/fn', 'игроки рядом' }, { '/fi ID', 'меню действий с игроком' },
            { '/stop', 'остановить отыгровку' }, { '/fp N', 'запустить шаблон пиара' }, { '/fai', 'авто-инвайт вкл/выкл' },
            { '/fspawn [сек]', 'спавн семейного транспорта' }, { '/fhstats', 'краткая статистика' },
            { '/fhdbg', 'отладка' }, { '/fhdump', 'сохранить дамп' },
        }) do
            imgui.TextColored(T.accent, r[1]); same(); dim('— ' .. r[2])
        end
        imgui.Spacing()
        dim('Family Helper ' .. thisScript().version .. ' — версия для заместителей. Автор: Roman Kovalenko')
    end
    local function login(S)
        local c = cfg.rc
        hdr('Автореконнект')
        toggle('Переподключаться при обрыве', c, 'on')
        toggle('После кика / закрытия соединения', c, 'on_kicked')
        toggle('Сервер отклонил подключение', c, 'on_rejected')
        toggle('После бана', c, 'on_banned')
        toggle('Неверный пароль сервера', c, 'on_password')
        stepper('Задержка перед реконнектом', c, 'delay', 1, 60, 1, ' с')
        hdr('Автовход в аккаунт')
        toggle('Входить автоматически', c, 'auto_login')
        dimw('Логин и пароль хранятся в файле настроек открытым текстом — не передавайте этот файл другим.')
        field('Логин', c, 'login', 64, 260 * S)
        field('Пароль', c, 'password', 64, 260 * S)
        local ok, list = pcall(decodeJson, c.spawn_json or '')
        if ok and type(list) == 'table' and #list > 0 then
            imgui.Text('Место появления')
            local labels, sel = {}, nil
            for i, it in ipairs(list) do
                labels[i] = U(RT.to_mem(tostring(it.id) .. '. ' .. tostring(it.spawn)))
                if tonumber(it.id) == tonumber(c.spawn) then sel = i end
            end
            local pk = chips(labels, sel, 'rcsp')
            if pk then c.spawn = tonumber(list[pk].id) or 0; mark() end
        else
            dim('Список мест появления появится после первого входа с включённым автовходом.')
        end
    end
    PAGES[7] = { 'Настройки', { { 'Профиль', profile }, { 'Вид', look }, { 'Экран', screen }, { 'Прочее', misc }, { 'Вход', login } } }
end

---------------------------------------------------------------- ОКНА И ЭКРАННЫЕ ЭЛЕМЕНТЫ
do
---------------------------------------------------------------- ОКНА: безопасная обёртка и «не терять окно за краем экрана»
-- Begin/End всегда парные, ошибка внутри окна не ломает кадр, а окно, ушедшее за экран, возвращается.
X.do_v, X.do_t = false, -1
-- true, если открыт игровой диалог (чтобы не рисовать плашки поверх него; кэш 0.15 с).
local function dialog_open()
    local now = os.clock()
    if now - X.do_t < 0.15 then return X.do_v end
    X.do_t = now
    local ok, r = pcall(sampIsDialogActive)
    X.do_v = ok and r and true or false
    return X.do_v
end
-- true, если очередь занята дольше секунды (для кнопки СТОП).
local function busy_long()
    if not q_busy() then X.busy_since = nil; return false end
    X.busy_since = X.busy_since or os.clock()
    return os.clock() - X.busy_since > 1.0
end
-- безопасная зона: не заходим на элементы игры (миникарта и кнопки слева, меню и HUD справа, чат сверху)
-- Безопасная зона для начального положения окна: обходит миникарту, кнопки слева, меню справа и чат.
local function safe_rect()
    return sizeX * 0.165, sizeY * 0.105, sizeX * 0.855, sizeY * 0.985
end
X.safe_rect = safe_rect
-- Возвращает окно на экран, если оно уехало за край.
local function keep_onscreen(title)
    local ok, p, s = pcall(function() return imgui.GetWindowPos(), imgui.GetWindowSize() end)
    if not ok or not p or not s then return end
    local x0, y0, x1, y1 = 0, 0, sizeX, sizeY      -- двигать можно по всему экрану, но не за его край
    local nx = clamp(p.x, x0, math.max(x0, x1 - s.x))
    local ny = clamp(p.y, y0, math.max(y0, y1 - s.y))
    if math.abs(nx - p.x) > 1 or math.abs(ny - p.y) > 1 then UI.fix[title] = { nx, ny } end
end
-- Безопасная обёртка окна: Begin/End всегда парные, ошибка в body выводится в окне, позиция и размер сохраняются в cfg.ui.
local function run_window(title, open, flags, body, fix_pos)
    local f = UI.fix[title]
    if f then imgui.SetNextWindowPos(ImVec2(f[1], f[2]), imgui.Cond.Always); UI.fix[title] = nil end
    if imgui.Begin(title, open, flags) then
        local ok, err = pcall(body)
        if not ok then imgui.TextColored(T.bad, 'Ошибка интерфейса: ' .. tostring(err)) end
        if fix_pos ~= false then pcall(keep_onscreen, title) end
    end
    imgui.End()
end
-- Подготовка кадра главного окна: тема, режим сенсорного экрана, перемещение окна только за заголовок.
local function frame_prep(self)
    if not T.text then apply_theme() end
    pcall(function()
        local io_ = imgui.GetIO()
        io_.ConfigWindowsMoveFromTitleBarOnly = true
        io_.ConfigFlags = bit.bor(io_.ConfigFlags, imgui.ConfigFlags.IsTouchScreen)   -- режим сенсорного экрана, как в оригинальном хелпере
    end)
    if not IS_MONET then
        self.HideCursor = false
        if not FONT_OK then imgui.GetIO().FontGlobalScale = UIS() end
    end
end
-- Подготовка кадра для плавающих элементов (плашка статуса, кнопки на экране).
local function overlay_prep(self)
    if not T.text then apply_theme() end
    pcall(function() imgui.GetIO().ConfigWindowsMoveFromTitleBarOnly = true end)
    if not IS_MONET then
        self.HideCursor = not sampIsCursorActive()
        if not FONT_OK then imgui.GetIO().FontGlobalScale = UIS() end
    end
end

-- Массовое приглашение: всем свободным рядом (до 8 за раз), кроме состоящих в семье, из ЧС и с исчерпанным лимитом.
local function invite_all_near()
    local sent = 0
    for _, p in ipairs(RT.nearby) do
        if sent >= 8 then break end                       -- не больше 8 за раз: очередь сама держит паузы
        if near_state(p) == 'free' then A.invite_quick(p.id); sent = sent + 1 end
    end
    return sent
end
X.invite_all_near = invite_all_near
X.frame_prep, X.overlay_prep, X.run_window = frame_prep, overlay_prep, run_window
X.busy_long, X.dialog_open = busy_long, dialog_open
do
    -- значки страниц рисуются примитивами (шрифт без иконок): дом, приглашение, семья, деньги, авто, журнал, настройки
    -- Рисует значок пункта меню фигурами (шрифт иконок не нужен): kind — тип значка.
    -- соответствие вкладки значку: Главная, Инвайт-центр, Управление, События/МП, Авто-пиар, Система
    local ICON = { 1, 2, 3, 8, 5, 7 }
    local function draw_icon(dl, kind, cx, cy, r, col)
        kind = ICON[kind] or kind
        local c = col32(col)
        local th = math.max(2, r * 0.16)
        if kind == 1 then            -- дом
            dl:AddTriangleFilled(ImVec2(cx - r, cy - r * 0.05), ImVec2(cx + r, cy - r * 0.05), ImVec2(cx, cy - r), c)
            dl:AddRectFilled(ImVec2(cx - r * 0.7, cy - r * 0.05), ImVec2(cx + r * 0.7, cy + r * 0.9), c, r * 0.1)
        elseif kind == 2 then        -- человек с плюсом
            dl:AddCircleFilled(ImVec2(cx - r * 0.25, cy - r * 0.45), r * 0.38, c)
            dl:AddRectFilled(ImVec2(cx - r * 0.85, cy + r * 0.1), ImVec2(cx + r * 0.35, cy + r * 0.9), c, r * 0.4)
            dl:AddLine(ImVec2(cx + r * 0.65, cy - r * 0.35), ImVec2(cx + r * 0.65, cy + r * 0.25), c, th)
            dl:AddLine(ImVec2(cx + r * 0.35, cy - r * 0.05), ImVec2(cx + r * 0.95, cy - r * 0.05), c, th)
        elseif kind == 3 then        -- двое
            dl:AddCircleFilled(ImVec2(cx - r * 0.45, cy - r * 0.45), r * 0.34, c)
            dl:AddCircleFilled(ImVec2(cx + r * 0.45, cy - r * 0.45), r * 0.34, c)
            dl:AddRectFilled(ImVec2(cx - r * 0.95, cy + r * 0.05), ImVec2(cx - r * 0.0, cy + r * 0.9), c, r * 0.35)
            dl:AddRectFilled(ImVec2(cx - r * 0.0, cy + r * 0.05), ImVec2(cx + r * 0.95, cy + r * 0.9), c, r * 0.35)
        elseif kind == 4 then        -- деньги
            dl:AddCircle(ImVec2(cx, cy), r * 0.95, c, 24, th)
            local sz = imgui.CalcTextSize('$')
            dl:AddText(ImVec2(cx - sz.x / 2, cy - sz.y / 2), c, '$')
        elseif kind == 5 then        -- авто (воспроизведение)
            dl:AddCircle(ImVec2(cx, cy), r * 0.95, c, 24, th)
            dl:AddTriangleFilled(ImVec2(cx - r * 0.3, cy - r * 0.45), ImVec2(cx - r * 0.3, cy + r * 0.45), ImVec2(cx + r * 0.5, cy), c)
        elseif kind == 8 then        -- флаг (события)
            dl:AddLine(ImVec2(cx - r * 0.6, cy - r * 0.95), ImVec2(cx - r * 0.6, cy + r * 0.95), c, th * 1.3)
            dl:AddTriangleFilled(ImVec2(cx - r * 0.6, cy - r * 0.95), ImVec2(cx + r * 0.95, cy - r * 0.35), ImVec2(cx - r * 0.6, cy + r * 0.2), c)
        elseif kind == 6 then        -- журнал
            for k = -1, 1 do
                dl:AddRectFilled(ImVec2(cx - r * 0.9, cy + k * r * 0.6 - r * 0.12), ImVec2(cx - r * 0.55, cy + k * r * 0.6 + r * 0.12), c, 2)
                dl:AddRectFilled(ImVec2(cx - r * 0.3, cy + k * r * 0.6 - r * 0.12), ImVec2(cx + r * 0.9, cy + k * r * 0.6 + r * 0.12), c, 2)
            end
        else                         -- настройки
            dl:AddCircle(ImVec2(cx, cy), r * 0.62, c, 20, th * 1.3)
            for a = 0, 7 do
                local an = a * math.pi / 4
                dl:AddLine(ImVec2(cx + math.cos(an) * r * 0.75, cy + math.sin(an) * r * 0.75),
                           ImVec2(cx + math.cos(an) * r * 1.0, cy + math.sin(an) * r * 1.0), c, th * 1.4)
            end
        end
    end

    -- пункт бокового меню: значок + подпись слева, активный подсвечен акцентом (как в оригинальном хелпере)
    -- Пункт бокового меню: значок + подпись; активный подсвечен; badge — число-счётчик.
    local function nav_item(label, selected, key, badge, w, h)
        local S = UIS()
        if X.nodraw then
            return imgui.Selectable(label .. (badge and badge > 0 and ('  (' .. badge .. ')') or '') .. '##nav' .. key, selected, 0, ImVec2(0, h))
        end
        local p = imgui.GetCursorScreenPos()
        local clicked = imgui.InvisibleButton('##nv' .. key, ImVec2(w, h))
        local hv = imgui.IsItemActive()
        local ok = pcall(function()
            local dl = imgui.GetWindowDrawList()
            local a = T.accent
            local bgc = selected and ImVec4(a.x * 0.45, a.y * 0.45, a.z * 0.45, 1) or (hv and T.row_hv or T.row)
            dl:AddRectFilled(p, ImVec2(p.x + w, p.y + h), col32(bgc), 6 * S)
            local ir = math.min(h * 0.28, 11 * S)
            if not X.noicon and not pcall(draw_icon, dl, key, p.x + 10 * S + ir, p.y + h / 2, ir, selected and a or T.dim) then X.noicon = true end
            local tsz = imgui.CalcTextSize(U(label))
            dl:AddText(ImVec2(p.x + 20 * S + ir * 2, p.y + (h - tsz.y) / 2), col32(selected and T.text or ImVec4(0.75, 0.75, 0.78, 1)), U(label))
            if badge and badge > 0 then
                local txt = tostring(badge)
                local bwid = math.max(22 * S, imgui.CalcTextSize(txt).x + 12 * S)
                chip(dl, p.x + w - bwid - 6 * S, p.y + (h - 22 * S) / 2, p.x + w - 6 * S, p.y + (h + 22 * S) / 2, txt, T.warn, S)
            end
        end)
        if not ok then X.nodraw = true end
        return clicked
    end

    -- нижняя строка состояния: всегда на виду
    -- Нижняя строка состояния: ждём / вступили / отказ / онлайн, приглашено сегодня.
    local function status_bar(S, h)
        card('##bar', 0, h, function()
            local me = L(my_nick())
            local w_ = track_counts()
            imgui.TextColored(T.warn, ('Ждём %d'):format(w_)); same()
            imgui.TextColored(T.ok, ('   Вступили %d'):format(RT.trk_ok)); same()
            imgui.TextColored(T.bad, ('   Отказ %d'):format(RT.trk_no)); same()
            imgui.TextColored(T.dim, ('   Онлайн %d'):format(fm.online_n))
            local txt = ('Сегодня приглашено: %d'):format(me.day or 0)
            local tw_ = imgui.CalcTextSize(txt).x
            same()
            imgui.SetCursorPosX(math.max(imgui.GetCursorPosX() + 8 * S, imgui.GetWindowWidth() - tw_ - 20 * S))
            imgui.TextColored(T.accent, txt)
        end)
    end

    -- шапка страницы: заголовок слева, быстрый переключатель авто-инвайта и СТОП справа (доступны на любой вкладке)
    -- Шапка страницы: заголовок и кнопка СТОП (только пока идёт отправка).
    local function page_header(S, title)
        local avail = imgui.GetContentRegionAvail().x
        local x0 = imgui.GetCursorPosX()
        local y0 = imgui.GetCursorPosY()
        big(title, T.text, 1.3)
        if q_busy() then
            local sw = 100 * S
            imgui.SetCursorPosY(y0 - 4 * S)
            imgui.SetCursorPosX(x0 + avail - sw - 18 * S)
            if btn('СТОП##hd', sw, 34 * S, 'bad') then q_stop() end
        end
        imgui.Dummy(ImVec2(0, 2 * S))
    end

    -- Рисует текущую страницу: вкладки подразделов (TabBar) и содержимое выбранного подраздела.
    local function render_page(S)
        local pg = PAGES[UI.tab]
        page_header(S, pg[1])
        local subs = pg[2]
        if #subs > 1 and not X.notabs then
            if imgui.BeginTabBar('##tb' .. UI.tab) then
                for i, sb in ipairs(subs) do
                    if imgui.BeginTabItem(sb[1] .. '##ti' .. UI.tab .. i) then
                        if UI.sub[UI.tab] ~= i then UI.sub[UI.tab] = i; UI.to_top = true end
                        imgui.Spacing()
                        sb[2](S)
                        imgui.EndTabItem()
                    end
                end
                imgui.EndTabBar()
            end
        else
            local fn
            if #subs > 1 then   -- запасной вариант: кнопки вместо вкладок
                local labels = {}
                for i, s in ipairs(subs) do labels[i] = s[1] end
                local cur = clamp(UI.sub[UI.tab] or 1, 1, #subs)
                local pk = X.seg(labels, cur, 'sub' .. UI.tab)
                if pk then UI.sub[UI.tab] = pk; cur = pk; UI.to_top = true end
                fn = subs[cur][2]
                imgui.Spacing()
            else
                fn = subs[1][2]
            end
            fn(S)
        end
        imgui.Dummy(ImVec2(0, 10 * S))
    end

    imgui.OnFrame(function() return W.main[0] end, function(self)
        frame_prep(self)
        local S = UIS()
        local sx0, sy0, sx1, sy1 = X.safe_rect()
        local sw, sh = sx1 - sx0, sy1 - sy0
        imgui.SetNextWindowPos(ImVec2((sx0 + sx1) / 2, (sy0 + sy1) / 2), imgui.Cond.FirstUseEver, ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(ImVec2(math.min(sw * 0.94, 900 * S), math.min(sh * 0.94, 540 * S)), imgui.Cond.FirstUseEver)
        pcall(imgui.SetNextWindowSizeConstraints, ImVec2(math.min(480 * S, sw), math.min(280 * S, sh)), ImVec2(sizeX, sizeY))
        local u = cfg.ui
        if (tonumber(u.ww) or 0) > 0 then
            imgui.SetNextWindowPos(ImVec2(clamp(u.wx or 0, 0, sizeX - 60), clamp(u.wy or 0, 0, sizeY - 40)), imgui.Cond.FirstUseEver)
            imgui.SetNextWindowSize(ImVec2(math.min(u.ww, sizeX), math.min(u.wh, sizeY)), imgui.Cond.FirstUseEver)
        end
        run_window(' Dominate Fam Helper  v' .. thisScript().version .. '##fh_main', W.main, imgui.WindowFlags.NoCollapse, function()
            do   -- запоминаем положение и размер окна
                local ok_, wp, ws = pcall(function() return imgui.GetWindowPos(), imgui.GetWindowSize() end)
                if ok_ and wp and ws then
                    local wi, hi, xi, yi = math.floor(ws.x), math.floor(ws.y), math.floor(wp.x), math.floor(wp.y)
                    if (wi ~= u.ww or hi ~= u.wh or xi ~= u.wx or yi ~= u.wy) and os.clock() - (X.gt or 0) > 1 then
                        u.ww, u.wh, u.wx, u.wy = wi, hi, xi, yi
                        X.gt = os.clock(); mark()
                    end
                end
            end
            -- левая панель: карточка профиля, 6 вкладок, подвал с версией
            local rail = math.min(172 * S, imgui.GetContentRegionAvail().x * 0.28)
            child('##nav', rail, 0, true, function()
                local st = imgui.GetStyle()
                local inner = rail - 2 * st.WindowPadding.x
                local g = st.ItemSpacing.y
                local prof_h, foot_h = 52 * S, 26 * S
                -- профиль: акцентный квадрат с буквой, ник и ранг
                card('##prof', 0, prof_h, function()
                    local p0 = imgui.GetCursorScreenPos()
                    local sq = 30 * S
                    local ok_ = pcall(function()
                        local dl = imgui.GetWindowDrawList()
                        dl:AddRectFilled(p0, ImVec2(p0.x + sq, p0.y + sq), col32(T.accent), 8 * S)
                        local d = imgui.CalcTextSize('D')
                        dl:AddText(ImVec2(p0.x + (sq - d.x) / 2, p0.y + (sq - d.y) / 2), col32(T.on), 'D')
                    end)
                    imgui.Dummy(ImVec2(sq, sq)); same()
                    imgui.BeginGroup()
                    local nk = my_nick()
                    imgui.Text(X.trunc(nk ~= '' and nk or (cfg.me.nick or ''), inner - sq - 28 * S))
                    local rk = tonumber(cfg.me.rank) or 1
                    imgui.TextColored(T.accent, X.trunc('[' .. rk .. '] ' .. (cfg.ranks[rk] or ''), inner - sq - 28 * S))
                    imgui.EndGroup()
                end)
                local n = #PAGES
                local availh = imgui.GetContentRegionAvail().y - foot_h - g
                local th = math.max(30 * S, (availh - g * (n - 1)) / n)
                for i, pg in ipairs(PAGES) do
                    local badge
                    if i == 2 then badge = near_free() elseif i == 3 then badge = fm.online_n end
                    if nav_item(pg[1], UI.tab == i, i, badge, inner, th) then UI.tab = i; UI.to_top = true end
                end
                local upd = RT.upd and RT.upd.state == 'avail'
                imgui.TextColored(upd and T.warn or T.dim, upd and ('Обновление ' .. tostring(RT.upd.remote)) or ('v' .. thisScript().version))
            end, imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse)
            same()
            child('##right', 0, 0, false, function()
                local bar_h = 44 * S
                local ch = math.max(60 * S, imgui.GetContentRegionAvail().y - bar_h - imgui.GetStyle().ItemSpacing.y)
                child('##content', 0, ch, false, function()
                    if UI.to_top then pcall(imgui.SetScrollY, 0); UI.to_top = false end
                    render_page(S)
                    if not pcall(X.touch_scroll, S) then X.ts, FH_GUARD.block = nil, false end
                end)
                status_bar(S, bar_h)
            end)
        end)
    end)

end
do
    ------------------------------------------------------------ окно действий с игроком
    -- Окно действий: шапка с ником, ID, рангом и статусами.
    local function player_info(S, nick, id, rank, member, bl)
        big(U(nick), T.accent, 1.3)
        dim(U(ru_nick(nick)) .. (id and ('   ·   ID ' .. id) or '   ·   не в сети') ..
            (rank and ('   ·   ранг ' .. rank) or '') .. (member and '   ·   в семье' or ''))
        if bl then imgui.TextColored(T.bad, 'В чёрном списке: ' .. U(bl.reason or '')) end
    end

    -- Окно действий: левая колонка (быстрый и РП-инвайт, смена ранга, отыгровки биндера).
    local function player_left(S, nick, id, rank, member, bl)
        player_info(S, nick, id, rank, member, bl)
        if not member and id then
            hdr('Приглашение')
            local bw = colw(2)
            if btn('Быстрый инвайт##a', bw, 0, 'pri') then A.invite_quick(id) end
            same()
            if btn('РП-инвайт##a', bw, 0) then A.invite_rp(id) end
        end

        hdr('Ранг')
        local g = gap()
        local bs, aw = 40 * S, 120 * S
        local mid = imgui.GetContentRegionAvail().x - 2 * bs - aw - 3 * g - 1
        if btn('-##rk', bs, 40 * S) then UI.act.rank = math.max(1, UI.act.rank - 1) end
        same()
        imgui.PushStyleColor(imgui.Col.Button, T.frame); imgui.PushStyleColor(imgui.Col.ButtonHovered, T.frame)
        imgui.PushStyleColor(imgui.Col.ButtonActive, T.frame)
        imgui.Button(tostring(UI.act.rank) .. '  ' .. U(cfg.ranks[UI.act.rank] or '') .. '##rkv', ImVec2(mid, 40 * S))
        imgui.PopStyleColor(3)
        same()
        if btn('+##rk', bs, 40 * S) then UI.act.rank = math.min(10, UI.act.rank + 1) end
        same()
        if btn('Применить##rk', aw, 40 * S, 'pri') then A.set_rank(nick, UI.act.rank) end

        hdr('Отыгровки')
        if not id then dim('Игрок не в сети — отыгровки недоступны.') end
        local shown = 0
        local bw = colw(2)
        for i, b in ipairs(cfg.binder) do
            if id and b.on and b.menu and (b.arg or '') == 'id' then
                shown = shown + 1
                if shown % 2 == 0 then same() end
                if btn(U(b.desc ~= '' and b.desc or ('#' .. i)) .. '##bm' .. i, bw, 0) then q_lines(b.t, tonumber(b.d) or 1.5, id) end
            end
        end
        if id and shown == 0 then dim('Нет отыгровок для меню игрока (Авто → Биндер).') end
    end

    -- Окно действий: правая колонка («Управление»: мут, выговор, похвала, кик, чёрный список).
    local function player_right(S, nick, id, rank, member, bl)
        hdr('Управление')
        stepper('Мут, минут', UI.act, 'minutes', 1, 1440, 5)
        imgui.Text('Причина')
        w_text('', UI.act, 'reason', 100, -1, 'Причина (для мута, выговора, кика, ЧС)')
        imgui.Spacing()
        local bw = colw(2)
        if btn('Мут##a', bw, 0, 'bad') then A.mute(nick, UI.act.minutes, UI.act.reason) end
        same()
        if btn('Размут##a', bw, 0, 'ok') then A.unmute(nick) end
        if btn('Выговор##a', bw, 0, 'bad') then A.warn(nick, UI.act.reason) end
        same()
        if btn('Снять выговор##a', bw, 0, 'ok') then A.unwarn(nick) end
        if btn('Похвалить##a', bw, 0, 'pri') then A.praise(nick) end
        same()
        confirm_btn('Кик##a', 'kick_' .. nick, bw, 0, function() A.kick(nick, UI.act.reason); W.player[0] = false end)
        imgui.Spacing()
        if not bl then
            if btn('Добавить в чёрный список##a', -1, 0) then A.bl_add(nick, UI.act.reason) end
        else
            if btn('Убрать из чёрного списка##a', -1, 0, 'ok') then
                local _, idx = bl_find(nick); if idx then table.remove(cfg.blacklist, idx); mark() end
            end
        end
    end

    imgui.OnFrame(function() return W.player[0] and RT.sel ~= nil end, function(self)
        frame_prep(self)
        local S = UIS()
        local sx0, sy0, sx1, sy1 = X.safe_rect()
        local sw, sh = sx1 - sx0, sy1 - sy0
        imgui.SetNextWindowPos(ImVec2((sx0 + sx1) / 2, (sy0 + sy1) / 2), imgui.Cond.FirstUseEver, ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(ImVec2(math.min(sw * 0.94, 820 * S), math.min(sh * 0.94, 440 * S)), imgui.Cond.FirstUseEver)
        pcall(imgui.SetNextWindowSizeConstraints, ImVec2(math.min(420 * S, sw), math.min(260 * S, sh)), ImVec2(sizeX, sizeY))
        run_window('Действия с игроком##fh_player', W.player, imgui.WindowFlags.NoCollapse, function()
            local nick = RT.sel.nick
            local id = id_of(nick)
            local rank = rank_of(nick)
            if UI.act_nick ~= nick then UI.act_nick = nick; UI.act.rank = rank or 1 end
            local member = in_family(nick)
            local bl = bl_find(nick)
            if imgui.GetContentRegionAvail().x > 620 * S then
                local cw = colw(2)
                child('##pl', cw, 0, false, function() player_left(S, nick, id, rank, member, bl) end)
                same()
                child('##pr', cw, 0, false, function() player_right(S, nick, id, rank, member, bl) end)
            else
                child('##pone', 0, 0, false, function()
                    player_left(S, nick, id, rank, member, bl)
                    player_right(S, nick, id, rank, member, bl)
                end)
            end
        end)
    end)

end
do
    ------------------------------------------------------------ «Рядом»: приглашение одним касанием
    -- Строка игрока в окне «Рядом»: ник, дистанция, статус и кнопка приглашения.
    local function near_row(i, p)
        local S = UIS()
        local h = 46 * S
        local g = gap()
        local bw = 108 * S
        local w = imgui.GetContentRegionAvail().x
        local st, e = near_state(p)
        local lw = w - bw - g - 1
        local name = ('%s [%d]'):format(U(p.nick), p.id)
        local clicked = false
        if X.nodraw then
            clicked = imgui.Button(name .. '  ' .. math.floor(p.dist) .. ' м##nr' .. i, ImVec2(lw, h))
        else
            local p0 = imgui.GetCursorScreenPos()
            clicked = imgui.InvisibleButton('##nr' .. i, ImVec2(lw, h))
            local hv = imgui.IsItemHovered() or imgui.IsItemActive()
            local ok = pcall(function()
                local dl = imgui.GetWindowDrawList()
                local th = imgui.GetTextLineHeight()
                dl:AddRectFilled(p0, ImVec2(p0.x + lw, p0.y + h), col32(hv and T.row_hv or T.row), 10 * S)
                dl:AddText(ImVec2(p0.x + 14 * S, p0.y + h / 2 - th - 1 * S), col32(st == 'bl' and T.bad or T.text), name)
                dl:AddText(ImVec2(p0.x + 14 * S, p0.y + h / 2 + 2 * S), col32(T.dim), math.floor(p.dist) .. ' м')
            end)
            if not ok then X.nodraw = true end
        end
        same()
        if st == 'free' then
            if btn('Инвайт##ni' .. i, bw, h, 'pri') then A.invite_quick(p.id) end
        else
            local txt, colv
            if st == 'member' then txt, colv = 'в семье', T.dim
            elseif st == 'bl' then txt, colv = 'ЧС', T.bad
            elseif st == 'no' then txt, colv = 'отказ', T.bad
            elseif st == 'max' then txt, colv = 'лимит', T.dim
            else txt, colv = stat_text(e), T.warn end
            local p1 = imgui.GetCursorScreenPos()
            imgui.Dummy(ImVec2(bw, h))
            local ok = not X.nodraw and pcall(function()
                chip(imgui.GetWindowDrawList(), p1.x, p1.y + 4 * S, p1.x + bw, p1.y + h - 4 * S, txt, colv, S)
            end)
            if not ok then X.nodraw = true; imgui.TextColored(colv, txt) end
        end
        return clicked
    end

    X.near_row = near_row
    imgui.OnFrame(function() return W.pick[0] end, function(self)
        frame_prep(self)
        local S = UIS()
        imgui.SetNextWindowPos(ImVec2(clamp(cfg.ui.fb_x, 8, sizeX - 360 * S), clamp(cfg.ui.fb_y + 54 * S, 8, sizeY * 0.4)),
            imgui.Cond.Appearing)
        imgui.SetNextWindowSize(ImVec2(math.min(sizeX * 0.9, 360 * S), math.min(sizeY * 0.78, 430 * S)), imgui.Cond.FirstUseEver)
        run_window('Игроки рядом##fh_pick', W.pick, imgui.WindowFlags.NoCollapse, function()
            local free = near_free()
            local bw = colw(2)
            if btn(('Пригласить всех (%d)##na'):format(free), bw, 0, free > 0 and 'pri' or nil) then
                if invite_all_near() == 0 then sayu('Некого приглашать.') end
            end
            same()
            if btn((cfg.invite.auto_on and 'Авто: ВКЛ' or 'Авто: выкл') .. '##nat', bw, 0, cfg.invite.auto_on and 'ok' or nil) then
                cfg.invite.auto_on = not cfg.invite.auto_on; mark()
            end
            dim(('Игроков рядом: %d  ·  радиус %d м'):format(#RT.nearby, tonumber(cfg.ui.radius) or 15))
            imgui.Spacing()
            child('##nearbody', 0, 0, false, function()
                if #RT.nearby == 0 then dim('Рядом никого нет.') end
                for i, p in ipairs(RT.nearby) do
                    if near_row(i, p) then open_player(p.nick) end
                end
            end)
        end)
    end)

end
do
    ------------------------------------------------------------ панель на экране: FH · Рядом · Авто · СТОП
    local WF = imgui.WindowFlags
    local FB_FLAGS = WF.NoTitleBar + WF.NoResize + WF.NoScrollbar + WF.NoSavedSettings + WF.AlwaysAutoResize
                   + WF.NoMove + WF.NoBackground
    local NOIN = WF.NoInputs or WF.NoMouseInputs or 0
    local TR_FLAGS = WF.NoTitleBar + WF.NoResize + WF.NoScrollbar + WF.NoSavedSettings + WF.AlwaysAutoResize
                   + WF.NoMove + WF.NoFocusOnAppearing + NOIN
    local TR_EDIT_FLAGS = WF.NoTitleBar + WF.NoResize + WF.NoScrollbar + WF.NoSavedSettings + WF.AlwaysAutoResize
                   + WF.NoFocusOnAppearing

    -- верхняя «пилюля» (мини-HUD): Инвайт · Наказать · Сбор МП · Метка · /dom. Тянется за «DOMINATE».
    imgui.OnFrame(function() return cfg.ui.fb and not UI.tr_edit and not dialog_open() end, function(self)
        overlay_prep(self)
        local S = UIS() * (cfg.ui.fb_size or 1)
        if cfg.ui.fbv ~= 2 then      -- положение по умолчанию: сверху по центру
            cfg.ui.fbv = 2; cfg.ui.fb_x = sizeX * 0.5 - 270 * S; cfg.ui.fb_y = 6 * S; mark()
        end
        imgui.SetNextWindowPos(ImVec2(cfg.ui.fb_x, cfg.ui.fb_y), imgui.Cond.Always)
        imgui.Begin('##fh_dock', nil, FB_FLAGS)
        local ok, err = pcall(function()
            local bh = 34 * S
            btn('DOMINATE##dk', 112 * S, bh, 'pri')
            if imgui.IsItemActive() then
                local d = imgui.GetIO().MouseDelta
                UI.fb_drag = (UI.fb_drag or 0) + math.abs(d.x) + math.abs(d.y)
                if UI.fb_drag > 6 then
                    cfg.ui.fb_x = cfg.ui.fb_x + d.x
                    cfg.ui.fb_y = cfg.ui.fb_y + d.y
                end
            elseif imgui.IsItemDeactivated() then
                if (UI.fb_drag or 0) <= 6 then toggle_main() else mark() end
                UI.fb_drag = 0
            end
            local nfree = near_free()
            if #RT.nearby > 0 then X.near_seen = os.clock() end
            same()
            if btn((nfree > 0 and ('Инвайт %d'):format(nfree) or 'Инвайт') .. '##dki', 92 * S, bh, nfree > 0 and 'ok' or nil) then
                if nfree > 0 then W.pick[0] = not W.pick[0] else X.open_sheet('invite') end
            end
            same()
            if btn('Наказать##dkp', 92 * S, bh, 'bad') then X.open_sheet('punish') end
            same()
            if btn('Сбор МП##dkm', 92 * S, bh, T.warn) then q_push(cfg.mp.call); RT.toast('Сбор на МП объявлен', 'warn') end
            same()
            if btn('Метка##dkl', 72 * S, bh) then q_push(cfg.mp.label); RT.toast('Метка отправлена в /fam') end
            if cfg.ui.dock_auto then
                same()
                if btn('Авто##dka', 66 * S, bh, cfg.invite.auto_on and 'ok' or nil) then
                    cfg.invite.auto_on = not cfg.invite.auto_on; mark()
                end
            end
            if busy_long() then
                same()
                if btn('СТОП##dks', 74 * S, bh, 'bad') then q_stop() end
            end
            -- панель не должна уезжать за экран
            local s = imgui.GetWindowSize()
            cfg.ui.fb_x = clamp(cfg.ui.fb_x, 0, math.max(0, sizeX - s.x))
            cfg.ui.fb_y = clamp(cfg.ui.fb_y, 0, math.max(0, sizeY - s.y))
        end)
        imgui.End()
    end)

    -- если панель выключена — СТОП всё равно должен быть под рукой
    imgui.OnFrame(function() return not cfg.ui.fb and busy_long() end, function(self)
        overlay_prep(self)
        local S = UIS()
        imgui.SetNextWindowPos(ImVec2(sizeX / 2, sizeY - 130 * S), imgui.Cond.Always, ImVec2(0.5, 1))
        imgui.Begin('##fh_stop', nil, FB_FLAGS)
        pcall(function() if btn('СТОП  (/stop)##stopb', 170 * S, 40 * S, 'bad') then q_stop() end end)
        imgui.End()
    end)

    ------------------------------------------------------------ плашка статуса приглашений (не мешает касаниям, двигается в режиме перемещения)
    -- Нужно ли показывать плашку статуса на экране (есть свежие записи трекера).
    local function tr_visible()
        local now = os.time()
        local n = 0
        for _, e in ipairs(RT.track) do
            if e.st == 'wait' or now - (e.t2 or e.t) < 90 then n = n + 1 end
        end
        return n
    end
    imgui.OnFrame(function() return cfg.ui.tr_on and (UI.tr_edit or (tr_visible() > 0 and not dialog_open())) end, function(self)
        overlay_prep(self)
        local S = UIS()
        local edit = UI.tr_edit
        if edit and not IS_MONET then self.HideCursor = false end
        local px, py = (cfg.ui.tr_px or 0.745) * sizeX, (cfg.ui.tr_py or 0.2) * sizeY
        imgui.SetNextWindowPos(ImVec2(px, py), edit and imgui.Cond.Appearing or imgui.Cond.Always)
        imgui.Begin('##fh_tr', nil, edit and TR_EDIT_FLAGS or TR_FLAGS)
        local ok, err = pcall(function()
            local w_, ok_, no_ = track_counts()
            imgui.TextColored(T.accent, 'Приглашения')
            same()
            imgui.TextColored(T.dim, ('ждём %d · вступили %d · отказ %d'):format(w_, ok_, no_))
            local rw = 300 * S
            local now, shown = os.time(), 0
            for _, e in ipairs(RT.track) do
                if shown >= (cfg.ui.tr_n or 5) then break end
                if e.st == 'wait' or now - (e.t2 or e.t) < 90 then
                    shown = shown + 1
                    track_row(e, rw, 32 * S)
                end
            end
            if edit then
                if shown == 0 then
                    track_row({ nick = G('Пример_Игрок'), st = 'wait', t = now - 12, n = 1 }, rw, 32 * S)
                    track_row({ nick = G('Другой_Игрок'), st = 'ok', t = now - 30, t2 = now - 5, n = 1 }, rw, 32 * S)
                end
                imgui.TextColored(T.dim, 'Перетащите плашку на удобное место')
                if btn('Готово##tre', rw, 36 * S, 'pri') then UI.tr_edit = false; mark() end
            end
            -- положение хранится в долях экрана; плашка не выходит за край
            local p, s = imgui.GetWindowPos(), imgui.GetWindowSize()
            local nx = clamp(p.x, 0, math.max(0, sizeX - s.x)) / sizeX
            local ny = clamp(p.y, 0, math.max(0, sizeY - s.y)) / sizeY
            if math.abs(nx - (cfg.ui.tr_px or 0)) > 0.0005 or math.abs(ny - (cfg.ui.tr_py or 0)) > 0.0005 then
                cfg.ui.tr_px, cfg.ui.tr_py = nx, ny; mark()
            end
        end)
        imgui.End()
    end)
end
end

---------------------------------------------------------------- ДИЗАЙН ПО МАКЕТУ: новые страницы, шторка, тосты
-- Здесь собраны страницы, которых не было раньше (Главная, Радар, Состав, События/МП, Обновление),
-- шторка «Инвайт / Наказать», всплывающие уведомления, а в конце — сборка шести вкладок окна из
-- старых страниц (они остаются в PAGES[1..7] до самой сборки).
do
local WF = imgui.WindowFlags

---------------------------------------------------------------- ШТОРКА «Инвайт / Наказать»
W.sheet = imgui.new.bool(false)
UI.sheet = { mode = 'punish', sub = 1, target = '', minutes = 30, reason = G('Н.У. Dominate'), bl = false, rp = true }

-- Открывает шторку: mode — 'invite' или 'punish'; target — ID или ник (необязательно).
function X.open_sheet(mode, target, sub)
    local sh = UI.sheet
    sh.mode, sh.sub = mode or 'punish', sub or sh.sub or 1
    if target and target ~= '' then sh.target = tostring(target) end
    W.sheet[0] = true
end

RT.open_sheet = X.open_sheet   -- для тестов и других частей

-- Выполняет действие шторки; возвращает true, если действие отправлено.
local function sheet_submit()
    local sh = UI.sheet
    local tg = trim(sh.target or '')
    if tg == '' then RT.toast('Укажите ID или ник игрока', 'bad'); return false end
    local id = tonumber(tg) and valid_id(tg) or nil
    local nick = id and nick_of(id) or tg
    if tonumber(tg) and not id then RT.toast('Игрок с таким ID не найден', 'bad'); return false end
    if sh.mode == 'invite' then
        if not id then RT.toast('Для инвайта нужен ID игрока онлайн', 'bad'); return false end
        if sh.rp then A.invite_rp(id) else A.invite_quick(id) end
        RT.toast('Инвайт: ' .. U(nick))
        return true
    end
    if sh.sub == 1 then A.warn(nick, sh.reason)
    elseif sh.sub == 2 then A.mute(nick, sh.minutes, sh.reason)
    else A.kick(nick, sh.reason) end
    if sh.bl then A.bl_add(nick, sh.reason) end
    RT.toast(({ 'Выговор', 'Мут', 'Кик' })[sh.sub] .. ': ' .. U(nick), 'warn')
    return true
end

imgui.OnFrame(function() return W.sheet[0] end, function(self)
    X.frame_prep(self)
    local S = UIS()
    local sx0, sy0, sx1, sy1 = X.safe_rect()
    imgui.SetNextWindowPos(ImVec2((sx0 + sx1) / 2, (sy0 + sy1) / 2), imgui.Cond.Appearing, ImVec2(0.5, 0.5))
    imgui.SetNextWindowSize(ImVec2(math.min((sx1 - sx0) * 0.9, 430 * S), 0), imgui.Cond.Appearing)
    local title = (UI.sheet.mode == 'invite' and 'Инвайт игрока' or 'Наказание') .. '##fh_sheet'
    X.run_window(title, W.sheet, WF.NoCollapse + WF.AlwaysAutoResize, function()
        local sh = UI.sheet
        local pick = X.seg({ 'Инвайт', 'Наказать' }, sh.mode == 'invite' and 1 or 2, 'shm')
        if pick then sh.mode = pick == 1 and 'invite' or 'punish' end
        imgui.Spacing()
        imgui.Text('ID или Nick_Name игрока')
        w_text('', sh, 'target', 40, -1, 'Например: 215')
        if sh.mode == 'invite' then
            toggle('РП-отыгровка (/me /do)', sh, 'rp')
            toggle('Приветствие в /fam', cfg.welcome, 'on')
        else
            local sp = X.seg({ 'Выговор', 'Мут', 'Кик / ЧС' }, sh.sub, 'shs')
            if sp then sh.sub = sp end
            if sh.sub == 2 then
                X.presets('Длительность мута, мин', sh, 'minutes', { 15, 30, 60, 120, 240 }, 'shmin')
            end
            imgui.Text('Причина')
            w_text('', sh, 'reason', 100, -1, 'Причина')
            local labels = { 'Н.У.', 'Оск', 'Неявка', 'Слив' }
            local texts = { 'Н.У. Dominate', 'Оск / Неадекват', 'Неявка на МП', 'Слив склада' }
            local pk = chips(labels, nil, 'shr')
            if pk then sh.reason = G(texts[pk]) end
            toggle('Занести в чёрный список семьи', sh, 'bl')
        end
        imgui.Spacing()
        local bw = colw(2)
        if btn('Отмена##shc', bw, 0) then W.sheet[0] = false end
        same()
        if btn('ВЫПОЛНИТЬ##shg', bw, 0, sh.mode == 'invite' and 'ok' or 'bad') then
            if sheet_submit() then W.sheet[0] = false end
        end
    end)
end)

---------------------------------------------------------------- ТОСТЫ (всплывающие уведомления справа сверху)
imgui.OnFrame(function() return #RT.toasts > 0 end, function(self)
    X.overlay_prep(self)
    local now, t = os.clock(), RT.toasts
    for i = #t, 1, -1 do if now - t[i].t > 4 then table.remove(t, i) end end
    if #t == 0 then return end
    local S = UIS()
    imgui.SetNextWindowPos(ImVec2(sizeX - 12 * S, 48 * S), imgui.Cond.Always, ImVec2(1, 0))
    local NOIN = WF.NoInputs or WF.NoMouseInputs or 0
    imgui.Begin('##fh_toast', nil, WF.NoTitleBar + WF.NoResize + WF.NoScrollbar + WF.NoSavedSettings
        + WF.AlwaysAutoResize + WF.NoMove + WF.NoFocusOnAppearing + NOIN)
    pcall(function()
        for _, x in ipairs(t) do
            local c = x.kind == 'ok' and T.ok or (x.kind == 'bad' and T.bad or (x.kind == 'warn' and T.warn or T.accent))
            imgui.TextColored(c, '●'); same(); imgui.Text(x.text)
        end
    end)
    imgui.End()
end)

---------------------------------------------------------------- ГЛАВНАЯ
-- Три карточки (данные из /fmembers и меню семьи), быстрые действия, объявление в /fam и таймеры МП.
local function dash(S)
    local cw = colw(3)
    local core, cr = 0, tonumber(cfg.mp.core_rank) or 6
    for _, e in pairs(fm.online) do if (e.rank or 0) >= cr then core = core + 1 end end
    X.stat('d1', 'Онлайн семьи', tostring(fm.online_n), T.ok, cw); same()
    X.stat('d2', ('Основной состав [%d+]'):format(cr), core .. ' в сети', T.accent, cw); same()
    X.stat('d3', 'Общак семьи', RT.fam and ('$' .. money(RT.fam.money)) or 'нет данных', T.warn, cw)
    if not RT.fam then dim('Общак: «Управление → Инфо → Обновить» (откроется меню семьи, закройте его).') end

    hdr('Быстрые действия')
    local bw = colw(3)
    local bh = 54 * S
    local acts = {
        { ('Радар инвайтов\n%d рядом'):format(near_free()), function() UI.tab = 2; UI.sub[2] = 1; UI.to_top = true end, 'pri' },
        { 'Сбор на МП\nобъявить в /fam', function() q_push(cfg.mp.call); RT.toast('Сбор на МП объявлен', 'warn') end },
        { 'Спавн транспорта\nс предупреждением', function() A.spawn() end },
        { 'Пиар сейчас\nследующее сообщение', function() RT.pr_now() end },
        { 'Выдать выговор\nмут / кик', function() X.open_sheet('punish') end, 'bad' },
        { 'Обновить онлайн\n/fmembers', function() fm_request(); RT.toast('Запрошен список онлайн') end },
    }
    for i, a in ipairs(acts) do
        if btn(a[1] .. '##qa' .. i, bw, bh, a[3]) then a[2]() end
        if i % 3 ~= 0 then same() end
    end

    hdr('Объявление в /fam')
    UI.dash = UI.dash or { msg = '' }
    local aw = 110 * S
    w_text('', UI.dash, 'msg', 120, imgui.GetContentRegionAvail().x - aw - gap() - 1, 'Срочное объявление для состава...')
    same()
    if btn('Отправить##an', aw, 0, 'pri') then
        local m = trim(UI.dash.msg or '')
        if m ~= '' then q_push('/fam ' .. m); UI.dash.msg = ''; RT.toast('Отправлено в /fam', 'ok') end
    end

    hdr('Ближайшие события (МСК)')
    local evs = cfg.mp.events
    if #evs == 0 then dim('Список событий пуст — добавьте в «События / МП».') end
    local n = math.max(1, #evs)
    local ew = colw(math.min(3, n))
    for i, ev in ipairs(evs) do
        local left = RT.mp_left(ev)
        local soon = ev.on and left <= (tonumber(cfg.mp.notify_min) or 5) * 60
        card('##ev' .. i, ew, 62 * S, function()
            dim(('%02d:%02d  %s'):format(ev.h or 0, ev.m or 0, ''))
            imgui.Text(X.trunc(ev.name or '', ew - 24 * S))
            local ss = math.floor(left)
            imgui.TextColored(ev.on and (soon and T.warn or T.accent) or T.dim,
                ev.on and ('%02d:%02d:%02d'):format(math.floor(ss / 3600), math.floor(ss % 3600 / 60), ss % 60) or 'выкл')
        end)
        if i % 3 ~= 0 and i < #evs then same() end
    end
end

---------------------------------------------------------------- ИНВАЙТ-ЦЕНТР: радар
-- Ручной инвайт по ID, фильтр по уровню и сканер зоны (игроки рядом, как «Рядом» в пилюле).
local function radar(S)
    hdr('Ручной инвайт по ID')
    UI.rd = UI.rd or { id = '', rp = true }
    local bw = 170 * S
    w_text('', UI.rd, 'id', 8, imgui.GetContentRegionAvail().x - bw - gap() - 1, 'ID игрока')
    same()
    if btn('Принять + РП##ri', bw, 0, 'ok') then
        local id = valid_id(UI.rd.id)
        if not id then RT.toast('Игрок с таким ID не найден', 'bad')
        else
            if UI.rd.rp then A.invite_rp(id) else A.invite_quick(id) end
            RT.toast('Инвайт: ' .. U(nick_of(id))); UI.rd.id = ''
        end
    end
    toggle('РП-отыгровка (/me /do)', UI.rd, 'rp')
    toggle('Приветствие в /fam после вступления', cfg.welcome, 'on')

    hdr('Сканер зоны')
    stepper('Радиус сканера', cfg.ui, 'radius', 5, 50, 5, ' м')
    stepper('Мин. уровень игрока (0 — все)', cfg.ui, 'min_lvl', 0, 50, 1)
    local free = near_free()
    local hw = colw(2)
    if btn(('Пригласить всех (%d)##ra'):format(free), hw, 0, free > 0 and 'pri' or nil) then
        if X.invite_all_near() == 0 then RT.toast('Некого приглашать', 'warn') end
    end
    same()
    if btn((cfg.invite.auto_on and 'Авто-инвайт: ВКЛ' or 'Авто-инвайт: выкл') .. '##rat', hw, 0, cfg.invite.auto_on and 'ok' or nil) then
        cfg.invite.auto_on = not cfg.invite.auto_on; mark()
    end
    local shown, minl = 0, tonumber(cfg.ui.min_lvl) or 0
    for i, p in ipairs(RT.nearby) do
        local okl, lvl = pcall(sampGetPlayerScore, p.id)
        if minl <= 0 or (okl and (tonumber(lvl) or 0) >= minl) then
            shown = shown + 1
            if X.near_row(i, p) then open_player(p.nick) end
        end
    end
    if shown == 0 then dim('Рядом никого нет (или все ниже порога уровня).') end

    hdr('Последние приглашения')
    track_list(8, 'Приглашений пока не было.')
end

---------------------------------------------------------------- УПРАВЛЕНИЕ: состав
-- Поиск и фильтры по списку онлайн/оффлайн; касание строки открывает окно действий над игроком.
local function roster(S)
    UI.rs = UI.rs or { q = '', f = 1, more = 60 }
    local rs = UI.rs
    w_text('', rs, 'q', 40, -1, 'Поиск по нику...')
    local pk = chips({ 'Все', 'Онлайн', 'Замы', 'Оффлайн' }, rs.f, 'rsf')
    if pk then rs.f = pk; rs.more = 60 end
    local q = lower1251(trim(rs.q or ''))
    local list = {}
    local function add(nick, rank, right, off)
        if q == '' or lower1251(nick):find(q, 1, true) then list[#list + 1] = { nick = nick, rank = rank or 0, right = right, off = off } end
    end
    if rs.f ~= 4 then
        for nick, e in pairs(fm.online) do
            if rs.f ~= 3 or (e.rank or 0) >= 8 then
                add(nick, e.rank, ('ранг %s  ·  ур. %s'):format(e.rank or '?', e.lvl or '?'), false)
            end
        end
    end
    if rs.f == 1 or rs.f == 4 then
        for nick, days in pairs(fm.offline) do
            if not fm.online[nick] then add(nick, 0, ('оффлайн %s дн.'):format(tonumber(days) or 0), true) end
        end
    end
    table.sort(list, function(a, b)
        if a.off ~= b.off then return not a.off end
        if a.rank ~= b.rank then return a.rank > b.rank end
        return a.nick < b.nick
    end)
    dim(('Найдено: %d  ·  онлайн %d'):format(#list, fm.online_n))
    for i = 1, math.min(#list, rs.more) do
        local m = list[i]
        if list_row('rs' .. i .. m.nick, U(m.nick), m.right, m.off and T.dim or nil) then open_player(m.nick) end
    end
    if #list > rs.more and btn('Показать ещё##rsm', -1, 0) then rs.more = rs.more + 60 end
    if fm.updated == 0 then dim('Список не загружен — нажмите «Обновить онлайн» на Главной.') end
end

---------------------------------------------------------------- СОБЫТИЯ / МП
-- Таймеры мероприятий (время по МСК), напоминание в /fam, готовые тактические команды.
local function events(S)
    local m = cfg.mp
    card('##mph', 0, 64 * S, function()
        big('Координация мероприятий', T.text, 1.15)
        dim('Сбор, закуп и команды в /fam')
    end)
    if btn('Объявить сбор##mpc', -1, 0, 'pri') then q_push(m.call); RT.toast('Сбор на МП объявлен', 'warn') end
    toggle('Напоминание в /fam перед МП', m, 'notify')
    stepper('За сколько минут напомнить', m, 'notify_min', 1, 30, 1, ' мин')
    stepper('Основной состав: от ранга', m, 'core_rank', 1, 10, 1)

    hdr('Расписание (МСК)')
    UI.mpe = UI.mpe or { edit = false }
    for i, ev in ipairs(m.events) do
        local left = RT.mp_left(ev)
        local ss = math.floor(left)
        toggle(('%s  ·  %02d:%02d  ·  через %02d:%02d:%02d'):format(U(ev.name or ''), ev.h or 0, ev.m or 0,
            math.floor(ss / 3600), math.floor(ss % 3600 / 60), ss % 60), ev, 'on', nil, 'mp' .. i)
        if UI.mpe.edit then
            field('Название', ev, 'name', 40, 260 * S)
            stepper('Час', ev, 'h', 0, 23, 1)
            stepper('Минута', ev, 'm', 0, 59, 5)
            confirm_btn('Удалить событие', 'mpd' .. i, 220 * S, 0, function() table.remove(m.events, i); mark() end)
        end
    end
    if UI.mpe.edit and btn('+ Добавить событие##mpa', -1, 0) then
        m.events[#m.events + 1] = { name = G('Новое событие'), h = 20, m = 0, on = true }; mark()
    end
    toggle('Редактировать расписание', UI.mpe, 'edit')

    hdr('Команды в /fam')
    local bw = colw(2)
    for i, c in ipairs(m.cmds) do
        if btn(U(c.name or '') .. '##mc' .. i, bw, 0) then q_push(c.t); RT.toast(U(c.name or ''), 'warn') end
        if i % 2 == 1 and i < #m.cmds then same() end
    end
    toggle('Редактировать команды', UI.mpe, 'cedit')
    if UI.mpe.cedit then
        for i, c in ipairs(m.cmds) do
            imgui.Separator()
            field('Подпись', c, 'name', 40, 260 * S)
            w_text('', c, 't', 200, -1, 'Текст команды')
            confirm_btn('Удалить', 'mcd' .. i, 160 * S, 0, function() table.remove(m.cmds, i); mark() end)
        end
        if btn('+ Добавить команду##mca', -1, 0) then m.cmds[#m.cmds + 1] = { name = G('Команда'), t = G('/fam ') }; mark() end
    end
    hdr('Тексты кнопок пилюли')
    imgui.Text('Сбор МП'); w_text('', m, 'call', 200, -1, '/fam ...')
    imgui.Text('Метка'); w_text('', m, 'label', 200, -1, '/fam ...')
end

---------------------------------------------------------------- СИСТЕМА: обновление
-- Страница обновления с GitHub (логика — RT.upd_check / RT.upd_install в части 4).
local function update_page(S)
    local u = RT.upd
    hdr('Обновление скрипта')
    imgui.Text('Установлена версия: ' .. thisScript().version)
    local st = u.state
    if st == 'check' then imgui.TextColored(T.warn, 'Проверяю обновления...')
    elseif st == 'load' then imgui.TextColored(T.warn, 'Скачиваю и устанавливаю...')
    elseif st == 'done' then imgui.TextColored(T.ok, 'Установлена версия ' .. tostring(u.msg) .. '. Скрипт перезагружается.')
    elseif st == 'avail' then imgui.TextColored(T.warn, 'Доступна версия ' .. tostring(u.remote))
    elseif st == 'ok' then imgui.TextColored(T.ok, 'У вас последняя версия (на сервере ' .. tostring(u.remote) .. ')')
    elseif st == 'fail' then imgui.TextColored(T.bad, tostring(u.msg)) end
    if (u.notes or '') ~= '' and st == 'avail' then hdr('Что нового'); dimw(u.notes) end
    imgui.Spacing()
    local bw = colw(2)
    if btn('Проверить##uc', bw, 0, nil) then RT.upd_check(true) end
    same()
    if btn('Установить##ui', bw, 0, st == 'avail' and 'ok' or nil) then
        if st == 'avail' or st == 'fail' then RT.upd_install() else RT.toast('Нет доступной версии', 'warn') end
    end
    toggle('Проверять при запуске', cfg.upd, 'auto')
    dimw('Источник: GitHub (Cr4ckX0/DominateHub). Перед заменой файл проверяется (тот же скрипт, версия выше, компилируется), старая копия сохраняется рядом как .bak.')
end

---------------------------------------------------------------- СБОРКА ВКЛАДОК (6 по макету)
-- Старые страницы лежат в PAGES[1..7]: берём их подвкладки по имени и раскладываем по новым вкладкам.
local function sub(pi, name)
    for _, s in ipairs(PAGES[pi][2]) do if s[1] == name then return s[2] end end
    error('подвкладка не найдена: ' .. pi .. '/' .. name)
end
local new = {
    { 'Главная', { { '', dash } } },
    { 'Инвайт-центр', { { 'Радар', radar }, { 'Статус', sub(2, 'Статус') }, { 'Авто-инвайт', sub(2, 'Авто-инвайт') },
                        { 'После принятия', sub(2, 'После принятия') } } },
    { 'Управление', { { 'Состав', roster }, { 'Оффлайн', sub(3, 'Оффлайн') }, { 'Ранги', sub(3, 'Ранги') }, { 'ЧС', sub(3, 'ЧС') }, { 'Инфо', sub(3, 'Инфо') },
                      { 'Игрок', sub(4, 'Игрок') }, { 'Семья', sub(4, 'Семья') }, { 'Журнал', sub(6, '') } } },
    { 'События / МП', { { '', events } } },
    { 'Авто-пиар', { { 'Пиар', sub(5, 'Пиар') }, { 'Приветствия', sub(5, 'Приветствия') }, { 'Модерация', sub(5, 'Модерация') },
                     { 'Биндер', sub(5, 'Биндер') } } },
    { 'Система', { { 'Вид', sub(7, 'Вид') }, { 'Экран', sub(7, 'Экран') }, { 'Профиль', sub(7, 'Профиль') },
                   { 'Обновление', update_page }, { 'Вход', sub(7, 'Вход') }, { 'Прочее', sub(7, 'Прочее') } } },
}
for i = #PAGES, 1, -1 do PAGES[i] = nil end
for i, pg in ipairs(new) do PAGES[i] = pg end
end
