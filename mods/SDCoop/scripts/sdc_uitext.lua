-- SDCoop: what the co-op panel shows of the settings, and the texts of the
-- panel's frame, the notices and the version warning (Russian / English).
-- Data only: sdc_ui builds the widgets, sdc_i18n keeps every other text.
--
-- A setting is in the panel only when a player has a reason to change it.
-- The fix and diagnostic switches (about 120 of them: turning one off only
-- brings a fixed bug back) are left to config.ini, where each has its full
-- description.

local i18n = require("sdc_i18n")
local log = require("sdc_log")

local M = {}

-- who: "me" (this player's own game), "host" (the host decides, for
-- everyone), "each" (every player's own copy; best the same for all).
-- when (nil: at once): "join" (the next connection), "world" (the next world
-- load), "restart" (the next game start).
-- nums: number settings shown under the switch.
local function S(key, who, when, nums) return { key = key, who = who, when = when, nums = nums } end

-- The Settings tab, in the order shown. The first group starts open.
M.GROUPS = {
    { id = "screen", items = {
        S("players_hud", "me"), S("player_names", "me", nil, { "player_names_range", "player_names_near" }),
        S("chat", "me"), S("chat_sound", "me"), S("player_event_notes", "each"), S("client_hitmarker", "me"),
        S("hide_zero_damage_numbers", "me"), S("explosion_shake_zone", "each"), S("join_cover", "me", "join"),
    } },
    { id = "connect", items = {
        S("listen_on_load", "host", "world"), S("steam_link", "me", "restart"), S("steam_link_friends_only", "host"),
        S("auto_join", "me"), S("char_create", "me", "join"), S("fresh_client_progress", "me", "join"), S("lobby", "me", "restart"), S("menu_in_main_menu", "me"),
        S("update_check", "me", "restart"),
    } },
    { id = "together", items = {
        S("sync_env", "each"), S("no_pause", "host"), S("coop_slowtime_off", "each"), S("respawn_native", "me"),
        S("vehicle_seats", "host"),
        S("vehicle_seats_untuned", "host"), S("world_resource_to_inventory", "host"),
        S("respawn_delay", "host"), S("unstuck_cooldown", "me"),
    } },
    { id = "map", items = {
        S("gps_markers", "each"), S("gps_compass", "each"), S("map_markers_shared", "each"), S("map_shared", "each"),
    } },
    { id = "zombies", items = {
        S("ai_player_scaling", "host", nil, { "ai_player_scaling_pct", "ai_player_scaling_cap_pct" }),
        S("ai_toughness", "host", nil, { "ai_toughness_health_pct", "ai_toughness_damage_pct", "ai_toughness_cap_pct" }),
        S("ai_host_cap", "host", nil, { "ai_host_cap_zombies", "ai_host_cap_per_player", "ai_host_cap_max" }),
        S("ai_horde_continue", "host"), S("host_difficulty_sync", "host"),
        S("infestation_xp_shared", "each", nil, { "infestation_xp_radius_m" }),
    } },
    { id = "saves", items = {
        S("persist_clients", "host"), S("persist_restore_position", "host"), S("persist_follow_host_save", "host"),
        S("coop_autosave", "host"), S("deathbox_persist", "host"), S("deathbox_remove_empty", "host"),
        S("persist_period", "host"), S("backup_keep", "me"),
    } },
    { id = "quests", items = {
        S("quest_own", "host"), S("quest_bounty_shared", "host"), S("quest_tracker", "each"), S("quest_goto", "host"),
        S("quest_markers", "each"), S("quest_xp", "each"),
    } },
    { id = "keys", items = {
        S("menu_key", "me", "restart"), S("players_hud_key", "me", "restart"), S("chat_key", "me"),
        S("emote_wheel", "me"), S("emote_key", "me"), S("clear_key", "me"),
        S("stow_key", "me"),
        S("vehicle_seat_key", "me"),
    } },
    { id = "debug", items = { S("debug", "me"), S("log_batch_always", "me") } },
}

-- Numbers only the host reads, under a switch every player has.
M.HOST_NUMS = { infestation_xp_radius_m = true }

-- Is this setting shown to a player in this role? A client does not see what
-- only the host decides; alone or in the main menu a player may host next,
-- so there everything is shown.
function M.for_role(it, role) return role ~= "client" or it.who ~= "host" end

-- The World tab's rules (the host's; applied at once, as the rest of it).
M.RULES = {
    S("refuse_older_mod", "host"),
    S("friendly_fire", "host"), S("down_enabled", "host", nil, { "down_bleedout_s" }), S("coop_sleep_all", "host"),
    S("client_sleep_skips_night", "host"), S("teleport_to_players", "host"), S("client_cheats", "host"),
    S("clear_objects", "host"), S("clear_by_friends", "host"),
}

-- Every setting the panel can change (the tabs' own fields too).
function M.keys()
    local out = { host_ip = true, port = true, player_name = true, max_players = true }
    local function add(items)
        for _, it in ipairs(items) do
            out[it.key] = true
            for _, nk in ipairs(it.nums or {}) do out[nk] = true end
        end
    end
    for _, g in ipairs(M.GROUPS) do add(g.items) end
    add(M.RULES)
    return out
end

-- One or two plain sentences under each setting's name: { ru, en }.
-- Where a setting is shown: a GROUPS id, "world" (a world rule), or nil
-- (config.ini only). A number under a switch is where its switch is.
function M.where(key)
    local function has(items)
        for _, it in ipairs(items) do
            if it.key == key then return true end
            for _, nk in ipairs(it.nums or {}) do if nk == key then return true end end
        end
        return false
    end
    for _, g in ipairs(M.GROUPS) do if has(g.items) then return g.id end end
    if key == "max_players" or has(M.RULES) then return "world" end
    return nil
end

M.SHORT = {
    players_hud = { "Кто в мире и пинг, в правом верхнем углу. F8 показывает и скрывает.",
                    "Who is in the world and the ping, top right. F8 shows and hides it." },
    player_names = { "Имя игрока видно, когда вы смотрите на него или стоите рядом.",
                     "A player's name shows when you look at them or stand close." },
    player_names_range = { "Имя видно, если смотреть на игрока, до, м", "Name shows when you look at a player, up to, m" },
    player_names_near = { "Имя видно всегда, если игрок ближе, м", "Name always shows when closer than, m" },
    chat = { "Enter открывает строку чата внизу слева. Выключено: вы не видите сообщений и не пишете.",
             "Enter opens the chat line, bottom left. Off: you see no messages and can't write." },
    emote_wheel = { "Держите клавишу колеса, наведите мышью на эмоцию и отпустите. Другие игроки её увидят.",
                    "Hold the wheel key, point at an emote with the mouse and let go. The other players see it." },
    chat_sound = { "Тихий щелчок, когда приходит сообщение.", "A quiet click when a message comes." },
    player_event_notes = { "Сообщения о том, что игрок погиб или снова в игре.",
                           "Messages that a player died or is back in the game." },
    client_hitmarker = { "Метка попадания у прицела, когда вы подключены к другу.",
                         "The hit marker at the crosshair while you play in a friend's world." },
    hide_zero_damage_numbers = { "Не показывать цифру «0» при ударе ножом: настоящий урон считает хост.",
                                 "Hide the \"0\" on a knife hit: the host counts the real damage." },
    explosion_shake_zone = { "Экран трясёт только у тех, кто рядом со взрывом.",
                             "The screen shakes only for players near the explosion." },
    join_cover = { "Тёмный экран с ходом подключения вместо вида из-под земли, пока ваш персонаж не готов.",
                   "A dark screen with the join's progress instead of a view from under the ground." },
    listen_on_load = { "Любой загруженный вами мир сразу открыт для друзей.",
                       "Every world you load is open to friends right away." },
    steam_link = { "Игра через Steam без IP и VPN: друзья видят «Присоединиться к игре».",
                   "Play through Steam with no IP or VPN: friends see \"Join Game\"." },
    update_check = { "При запуске мод узнаёт на GitHub номер последней версии. Сам ничего не скачивает и не ставит.",
                     "At start the mod looks up the newest version number on GitHub. It downloads and installs nothing." },
    steam_link_friends_only = { "Через Steam заходят только ваши друзья. Выключено: может зайти и незнакомый игрок.",
                                "Only your Steam friends can join through Steam. Off: a stranger can join too." },
    auto_join = { "Из главного меню игра сама подключается к IP хоста. Пока включено, ваш мир для друзей не открывается.",
                  "From the main menu the game joins the host's IP by itself. While on, your own world is not opened to friends." },
    char_create = { "Перед первым подключением вы создаёте своего персонажа в редакторе игры.",
                    "Before the first join you make your own character in the game's editor." },
    lobby = { "Кнопка «Кооператив» в главном меню и в меню паузы.",
              "The Co-op button in the main menu and the pause menu." },
    menu_in_main_menu = { "Панель сама открывается в главном меню. Работает, только если кнопка «Кооператив» выключена.",
                          "The panel opens by itself in the main menu. Works only with the Co-op button turned off." },
    sync_env = { "Время суток и погода у всех как у хоста.", "Time of day and weather are the host's for everyone." },
    no_pause = { "Меню паузы не останавливает мир, пока в нём есть другие игроки.",
                 "The pause menu doesn't stop the world while other players are in it." },
    coop_slowtime_off = { "Замедление времени в инвентаре выключается, пока вы не одни.",
                          "The inventory's slow motion is off while you are not alone." },
    respawn_native = { "После смерти работают кнопки самой игры. Выключено: кнопки мода.",
                       "After death the game's own buttons are used. Off: the mod's buttons." },
    fresh_client_progress = { "В мире, где вас ещё не было, вы начинаете с 1 уровня без навыков.",
                              "In a world you have never been in you start at level 1 with no skills." },
    vehicle_seats = { "В больших машинах четыре места, а не два.", "Big cars seat four, not two." },
    vehicle_seats_untuned = { "Места ещё не подогнаны: пассажир может сидеть криво или наполовину в кузове.",
                              "These seats are not tuned yet: a passenger may sit crooked or half inside the body." },
    world_resource_to_inventory = { "Дерево, камень и металл друга попадают ему в инвентарь. Выключено: падают ему под ноги.",
                                    "A friend's wood, stone and scrap go into their inventory. Off: they drop at their feet." },
    respawn_delay = { "Если персонаж игрока пропал, вернуть его через, с",
                      "If a player's character is lost, give it back after, s" },
    unstuck_cooldown = { "Пауза кнопки «Перенести к хосту», с", "Pause of the \"Move to the host\" button, s" },
    gps_markers = { "Игроки с GPS видны на большой карте.", "Players with a GPS show on the big map." },
    gps_compass = { "Остальные игроки отмечены на компасе.", "The other players are marked on the compass." },
    map_markers_shared = { "Метки, поставленные на карте, видны всем.", "Markers put on the map show for everyone." },
    map_shared = { "Место, открытое одним игроком, появляется на карте у всех.",
                   "A place found by one player appears on everyone's map." },
    ai_player_scaling = { "Чем больше игроков рядом, тем больше группа зомби.",
                          "The more players are near, the bigger a zombie group." },
    ai_player_scaling_pct = { "Прибавка за каждого игрока, %", "Added per player, %" },
    ai_player_scaling_cap_pct = { "Группа не больше, % от обычной", "Group at most, % of normal" },
    ai_toughness = { "Чем больше игроков рядом, тем крепче зомби и сильнее их удар.",
                     "The more players are near, the tougher zombies are and the harder they hit." },
    ai_toughness_health_pct = { "Крепость: прибавка за игрока, %", "Toughness added per player, %" },
    ai_toughness_damage_pct = { "Удар: прибавка за игрока, %", "Damage added per player, %" },
    ai_toughness_cap_pct = { "Не больше, % от обычного", "At most, % of normal" },
    ai_host_cap = { "Предел живых зомби в мире: бережёт компьютер хоста.",
                    "A limit of living zombies in the world: it spares the host's computer." },
    ai_host_cap_zombies = { "Предел при 2–4 игроках", "Limit with 2–4 players" },
    ai_host_cap_per_player = { "Прибавка за каждого игрока сверх четырёх", "Added per player past four" },
    ai_host_cap_max = { "Предел не выше", "Limit never above" },
    ai_horde_continue = { "Орда маяка идёт, пока жив хотя бы один игрок.",
                          "A beacon horde goes on while at least one player lives." },
    host_difficulty_sync = { "Сложность у клиентов как у хоста: опыт, время обыска, износ оружия.",
                             "Clients get the host's difficulty: experience, search time, weapon wear." },
    infestation_xp_shared = { "Опыт за уничтоженное гнездо получают все, кто рядом.",
                              "Everyone near gets the experience for a destroyed nest." },
    infestation_xp_radius_m = { "Рядом: не дальше, м", "Near means within, m" },
    persist_clients = { "Персонажи друзей (вещи, уровень, место) сохраняются вместе с вашим миром.",
                        "Friends' characters (items, level, place) are saved with your world." },
    persist_restore_position = { "Вернувшийся игрок появляется там, где вышел. Выключено: рядом с хостом.",
                                 "A returning player appears where they left. Off: next to the host." },
    persist_follow_host_save = { "Если вы загрузили старое сохранение, друзья тоже вернутся к нему.",
                                 "When you load an older save, your friends go back to it too." },
    coop_autosave = { "Мир сохраняется каждые 10 минут, даже если автосохранение игры выключено.",
                      "The world is saved every 10 minutes even with the game's autosave off." },
    deathbox_persist = { "Ящики с вещами погибших переживают загрузку сохранения.",
                         "Boxes with dead players' items survive a save being loaded." },
    deathbox_remove_empty = { "Опустевший ящик погибшего исчезает.", "An emptied box of a dead player goes away." },
    persist_period = { "Запись персонажей на диск раз в, с (0: только с сохранением игры)",
                       "Characters written to disk every, s (0: only with a game save)" },
    backup_keep = { "Сколько копий сохранений хранить (0: все)", "Save backups to keep (0: all)" },
    quest_own = { "У каждого игрока свои задания, как в одиночной игре.",
                  "Every player has their own quests, as in single player." },
    quest_bounty_shared = { "Задание с ноутбука видят и выполняют все, опыт получает каждый.",
                            "A laptop quest is seen and done by all; everyone gets the experience." },
    quest_tracker = { "Задания группы показаны в трекере заданий.", "The group's quests show in the quest tracker." },
    quest_goto = { "«Дойти до места» засчитывается, когда дошёл любой игрок.",
                   "\"Go to the place\" counts when any player gets there." },
    quest_markers = { "Метки заданий группы на карте и компасе.", "The group's quest markers on the map and compass." },
    quest_xp = { "Опыт за задание группы получает каждый.", "Everyone gets the experience for a group quest." },
    menu_key = { "Клавиша этой панели", "The key of this panel" },
    players_hud_key = { "Клавиша таблицы игроков", "The key of the player table" },
    chat_key = { "Клавиша чата (Enter, Slash…)", "The chat key (Enter, Slash…)" },
    emote_key = { "Клавиша колеса эмоций", "The emote wheel key" },
    clear_key = { "Клавиша уборки предметов", "The key that clears things away" },
    stow_key = { "Клавиша: вещи из рюкзака — в ящики рядом, где уже лежат такие же",
                 "The key: things in the backpack go into boxes nearby that hold the same" },
    reload_back = { "При перезарядке старый магазин ложится на место нового, если помещается.",
                    "When you reload, the old magazine goes where the new one lay, if it fits." },
    quick_swap = { "Перетащите оружие, шлем, батарейку или фильтр на занятое место: старая вещь уйдёт в инвентарь.",
                   "Drag a weapon, helmet, battery or filter onto a taken place: the old one goes to the inventory." },
    ctrl_bags = { "Ctrl + щелчок достаёт вещь из сумки в инвентаре, а при открытой сумке кладёт в неё.",
                  "Ctrl + click takes an item out of a bag in the inventory, or puts it into the open bag." },
    vehicle_seat_key = { "Клавиша смены места в машине", "The key that changes seats in a car" },
    debug = { "Подробные записи в UE4SS.log. Включайте, когда разработчик просит лог.",
              "Detailed lines in UE4SS.log. Turn it on when the developer asks for a log." },
    log_batch_always = { "Меньше подвисаний на медленном диске. При вылете могут пропасть последние строки UE4SS.log.",
                         "Fewer hitches on a slow disk. A crash may lose the last lines of UE4SS.log." },
    refuse_older_mod = { "Игрок, чей мод старее вашего, не войдёт, пока не обновится. До 0.12.6 включительно он увидит только «Хост выгнал вас» — объясните причину. Тех, кто уже в мире, не выгоняет.",
                         "A player whose mod is older than yours can't join until they update. Up to 0.12.6 they only see \"The host removed you\": tell them why. Those already in the world stay." },
    friendly_fire = { "Игроки могут ранить друг друга пулями, ударами и взрывами. Выключено: не ранят, а зомби, падение, ловушки и своя граната ранят как обычно.",
                      "Players can hurt each other with bullets, hits and explosions. Off: they can't; zombies, falls, traps and your own grenade hurt as usual." },
    down_enabled = { "Смертельный удар сажает игрока на землю; напарник поднимает его, держа F.",
                     "A deadly hit puts a player on the ground; a teammate gets them up by holding F." },
    down_bleedout_s = { "Секунд до смерти лёжа (15–300)", "Seconds on the ground before death (15–300)" },
    coop_sleep_all = { "Ночь проходит, только когда спят все. Выключено: её пропускает первый, кто лёг.",
                       "The night passes only when everyone sleeps. Off: the first sleeper skips it." },
    client_sleep_skips_night = { "Сон подключённого игрока пропускает ночь, как сон хоста.",
                                 "A joined player's sleep skips the night, as the host's does." },
    teleport_to_players = { "Команда sdcoop_goto в консоли игры. К хосту сразу, к другому игроку с его согласия.",
                            "The sdcoop_goto command in the game console. To the host at once, to another player with their consent." },
    client_cheats = { "Подключённым игрокам доступно отладочное меню игры: предметы, неуязвимость, полёт.",
                      "Joined players can use the game's debug menu: items, invulnerability, flying." },
    clear_hint = { "Строка под прицелом, когда инструмент в руках и предмет можно убрать.", "A line under the crosshair when a thing can be cleared and the tool is in hand." },
    clear_objects = { "Мусор, мебель, заграждения и разбитые машины можно убрать ломом, молотком, кувалдой, киркой или ледорубом: держите U. Инструмент изнашивается.",
                      "Rubbish, furniture, road blocks and wrecks can be cleared with a crowbar, hammer, sledgehammer, pickaxe or ice axe: hold U. The tool wears down." },
    clear_by_friends = { "Выключено: убирать предметы можете только вы.", "Off: only you can clear things away." },
    max_players = { "Считая вас. 0: без ограничения.", "You included. 0: no limit." },
}

-- Names for settings sdc_i18n.LABEL has none for (until now only in config.ini).
M.LABEL = {
    player_names_range = true, player_names_near = true, respawn_delay = true, unstuck_cooldown = true,
    infestation_xp_radius_m = true, persist_period = true, backup_keep = true, menu_key = true,
    players_hud_key = true, chat_key = true, emote_key = true, clear_key = true, stow_key = true, vehicle_seat_key = true,
    max_players = { "Игроков не больше", "Players at most" },
}

local function lang_i() return i18n.language() == "en" and 2 or 1 end

-- The name of a setting's row. Number and key settings without a name of
-- their own use their one-line description as the name.
function M.label(key)
    local l = M.LABEL[key]
    if type(l) == "table" then return l[lang_i()] end
    if l and M.SHORT[key] then return M.SHORT[key][lang_i()] end
    return i18n.label(key)
end

function M.short(key)
    local s = M.SHORT[key]
    if not s or M.LABEL[key] == true then return "" end
    return s[lang_i()]
end

local STR = {
    ru = {
        tab_log = "Журнал", tab_log_n = "Журнал (%d)", version = "версия %s",
        ft_hint = "Изменения применяются сразу.", ft_saved = "Сохранено. Изменения применяются сразу.",
        ft_failed = "Не удалось сохранить настройки: config.ini недоступен для записи.",
        ft_restart = "Сохранено. Часть изменений заработает после перезапуска игры.",
        btn_close_key = "Закрыть, %s",
        set_sec_screen = "На экране", set_sec_connect = "Подключение", set_sec_together = "Игра вместе",
        set_sec_map = "Карта и метки", set_sec_zombies = "Зомби и сложность", set_sec_saves = "Сохранения",
        set_sec_quests = "Задания", set_sec_keys = "Клавиши", set_sec_debug = "Для отладки",
        tag_me = "только у вас", tag_host = "решает хост", tag_each = "у каждого своя настройка, лучше одинаковая",
        tag_join = "со следующего подключения", tag_world = "со следующей загрузки мира",
        tag_restart = "после перезапуска игры",
        set_cfg_caption = "Остальные переключатели (около 120) чинят отдельные ошибки совместной игры; менять их нужно, только если попросит разработчик. Они в файле config.ini в папке мода, у каждого там описание. Файл правят при закрытой игре.",
        btn_open_cfg = "Открыть папку с config.ini",
        credit = "SDCoop, автор Chepchek", credit_link = "Страница мода на GitHub",
        credit_opening = "Страница мода открыта в браузере (Alt+Tab).",
        cfg_opening = "Папка мода открыта в проводнике (Alt+Tab).",
        wa_edit_note = "Вы ещё не хост: правила начнут действовать, когда вы откроете мир для друзей.",
        wa_rules_cap = "Решает хост. Действуют сразу для всех игроков.",
        wa_limit = "Сейчас в мир войдёт не больше %d игроков, считая вас.",
        nt_card_hint = "%s — открыть",
        nt_chip = "Важных сообщений: %d", nt_chip_hint = "%s — прочитать",
        nt_ack = "Понятно", nt_ack_all = "Понятно, все (%d)",
        nt_more = "И ещё важных сообщений: %d. Они в настройках, раздел «Журнал».",
        nt_act_update = "Скачать новую версию", nt_act_world = "Открыть вкладку «Мир»", nt_act_bug = "Сообщить об ошибке",
        nt_err_hint = "Это ошибка мода. Сообщите о ней: %s, «Сообщить об ошибке».",
        lg_caption = "Сообщения мода за этот запуск игры. Новые сверху.",
        lg_empty = "Пока сообщений не было.", lg_waiting = "важное, не прочитано", lg_read = "важное, прочитано",
        lg_live = "ждёт вашего ответа", lg_over = "закрыто", lg_toast = "показано обычным сообщением",
        vg_title = "Версии мода не совпадают",
        vg_who_you = "У вас устаревшая версия мода", vg_who_host = "У хоста устаревшая версия мода",
        vg_who_diff = "У вас и у хоста разные версии мода",
        vg_you = "У вас", vg_host = "У хоста %s", vg_host_noname = "У хоста",
        vg_tag_old_you = "нужно обновить", vg_tag_new = "новее", vg_tag_old_host = "хосту нужно обновить",
        vg_tag_diff = "другая",
        steam_other_ver = "мод %s",
        wa_rule_on = "Включено: %s.", wa_rule_off = "Выключено: %s.", wa_rule_num = "%s: %s.",
        vg_body_you = "С разными версиями возможны ошибки: игроки видят разное, пропадают предметы, персонаж может не сохраниться. Лучше обновить мод и зайти снова.",
        vg_body_host = "Попросите хоста обновить SDCoop. Играть можно и так, но возможны ошибки: игроки видят разное, пропадают предметы, персонаж может не сохраниться.",
        vg_body_diff = "Какая из версий новее, понять не удалось. С разными версиями возможны ошибки: игроки видят разное, пропадают предметы, персонаж может не сохраниться.",
        vg_btn_update = "Скачать обновление", vg_btn_continue = "Всё равно играть", vg_btn_leave = "Отключиться",
        jc_err_old = "Хост не пускает старые версии мода",
        tab_play = "Играть вместе", st_players = "Игроков: %d",
        play_h_host = "Позвать друзей к себе", play_h_open = "Ваш мир открыт", play_h_client = "Вы в мире друга",
        play_h_join = "Зайти к другу", char_name_cap = "Как вас увидят другие игроки.",
        ip_fold = "Не получается зайти через Steam? Зайти по IP",
        ip_host_fold = "Друг не может зайти через Steam? Как зайти по IP",
        ip_host_steps = "1. Вы и друг ставите Radmin VPN и входите в одну сеть (в одной домашней сети это не нужно).\n2. Скопируйте свой IP из окна Radmin VPN и отправьте другу.\n3. Друг открывает «Играть вместе» → «Не получается зайти через Steam? Зайти по IP», вписывает ваш IP в поле «IP хоста» и нажимает «Подключиться».\nНе выходит? Разрешите игру в брандмауэре Windows. Без Radmin VPN и общей сети откройте на роутере порт 7777 (UDP).",
        vg_btn_join_anyway = "Подключиться всё равно", vg_btn_no_join = "Не подключаться",
        vg_under_load = "Мир хоста загружается под этим экраном. Персонаж ещё не в мире.",
        vg_under_pawn = "Ваш персонаж уже в мире хоста, а этот экран закрывает обзор.",
        vg_under_ready = "Мир загружен, персонаж готов. Игра появится, как только вы ответите.",
        vg_keys = "Enter: продолжить. Esc или %s: закрыть, предупреждение останется на экране.",
        vg_keys_pre = "Esc: не подключаться.",
        vg_update_opened = "Страница загрузки открыта в браузере (Alt+Tab). Устанавливать новую версию нужно при закрытой игре.",
        vg_update_failed = "Браузер не открылся. Адрес: github.com/Chepchek/SurrounDead-Coop/releases",
        jc_done_unsure = "Хост не ответил вовремя",
    },
    en = {
        tab_log = "History", tab_log_n = "History (%d)", version = "version %s",
        ft_hint = "Changes apply at once.", ft_saved = "Saved. Changes apply at once.",
        ft_failed = "Couldn't save the settings: config.ini can't be written.",
        ft_restart = "Saved. Some changes start working after a game restart.",
        btn_close_key = "Close, %s",
        set_sec_screen = "On screen", set_sec_connect = "Connection", set_sec_together = "Playing together",
        set_sec_map = "Map and markers", set_sec_zombies = "Zombies, difficulty", set_sec_saves = "Saves",
        set_sec_quests = "Quests", set_sec_keys = "Keys", set_sec_debug = "For debugging",
        tag_me = "only for you", tag_host = "the host decides", tag_each = "each player's own, best the same for all",
        tag_join = "from the next join", tag_world = "from the next world load", tag_restart = "after a game restart",
        set_cfg_caption = "The other switches (about 120) fix single co-op bugs; change them only when the developer asks. They are in config.ini in the mod's folder, each with its description. Edit the file with the game closed.",
        btn_open_cfg = "Open the folder with config.ini",
        credit = "SDCoop by Chepchek", credit_link = "The mod's page on GitHub",
        credit_opening = "The mod's page is open in your browser (Alt+Tab).",
        cfg_opening = "The mod's folder is open in Explorer (Alt+Tab).",
        wa_edit_note = "You are not hosting yet: the rules start working once you open your world to friends.",
        wa_rules_cap = "The host decides. They work at once for every player.",
        wa_limit = "Right now at most %d players can be in the world, you included.",
        nt_card_hint = "%s to open",
        nt_chip = "Important messages: %d", nt_chip_hint = "%s to read",
        nt_ack = "Got it", nt_ack_all = "Got it, all (%d)",
        nt_more = "And %d more important messages. They are in Settings, under History.",
        nt_act_update = "Download the new version", nt_act_world = "Open the World tab", nt_act_bug = "Report a bug",
        nt_err_hint = "This is a mod error. Please report it: %s, \"Report a bug\".",
        lg_caption = "The mod's messages since the game started. Newest first.",
        lg_empty = "No messages yet.", lg_waiting = "important, unread", lg_read = "important, read",
        lg_live = "waits for your answer", lg_over = "closed", lg_toast = "shown as an ordinary message",
        vg_title = "The mod versions don't match",
        vg_who_you = "Your mod is older than the host's", vg_who_host = "The host's mod is older than yours",
        vg_who_diff = "You and the host have different mod versions",
        vg_you = "You have", vg_host = "The host %s has", vg_host_noname = "The host has",
        vg_tag_old_you = "needs an update", vg_tag_new = "newer", vg_tag_old_host = "the host needs an update",
        vg_tag_diff = "different",
        steam_other_ver = "mod %s",
        wa_rule_on = "On: %s.", wa_rule_off = "Off: %s.", wa_rule_num = "%s: %s.",
        vg_body_you = "Different versions can cause errors: players see different things, items go missing, your character may not be saved. Better update the mod and join again.",
        vg_body_host = "Ask the host to update SDCoop. You can play like this, but errors are possible: players see different things, items go missing, your character may not be saved.",
        vg_body_diff = "It's not clear which version is newer. Different versions can cause errors: players see different things, items go missing, your character may not be saved.",
        vg_btn_update = "Download the update", vg_btn_continue = "Play anyway", vg_btn_leave = "Disconnect",
        jc_err_old = "The host doesn't let in older mod versions",
        tab_play = "Play together", st_players = "Players: %d",
        play_h_host = "Invite friends to your world", play_h_open = "Your world is open", play_h_client = "You are in a friend's world",
        play_h_join = "Join a friend", char_name_cap = "How other players see you.",
        ip_fold = "Can't join through Steam? Join by IP",
        ip_host_fold = "Friend can't join through Steam? How to join by IP",
        ip_host_steps = "1. You and your friend install Radmin VPN and join one network (not needed in one home network).\n2. Copy your IP from the Radmin VPN window and send it to your friend.\n3. Your friend opens Play together → \"Can't join through Steam? Join by IP\", types your IP in Host IP and presses Join.\nNot working? Allow the game in Windows Firewall. Without Radmin VPN or one home network, open port 7777 (UDP) on your router.",
        vg_btn_join_anyway = "Join anyway", vg_btn_no_join = "Don't join",
        vg_under_load = "The host's world is loading under this screen. Your character is not in it yet.",
        vg_under_pawn = "Your character is already in the host's world, and this screen blocks your view.",
        vg_under_ready = "The world is loaded and your character is ready. The game shows as soon as you answer.",
        vg_keys = "Enter: continue. Esc or %s: close; the warning stays on screen.",
        vg_keys_pre = "Esc: don't join.",
        vg_update_opened = "The download page is open in your browser (Alt+Tab). Install the new version with the game closed.",
        vg_update_failed = "The browser didn't open. Address: github.com/Chepchek/SurrounDead-Coop/releases",
        jc_done_unsure = "The host didn't answer in time",
    },
}
for lang, t in pairs(STR) do
    local into = type(i18n.STR) == "table" and i18n.STR[lang] or nil
    if type(into) == "table" then
        for k, v in pairs(t) do into[k] = v end
    end
end

return M
