-- Legacy Unbound's loot window. The server offers each kill's loot in a message of its own, which Hailstone's Personal Loot
-- window does not know, and what nobody answers is gone after 20 minutes. This lists what waits and sends the answers:
-- keep, sell, tribute, bank, vault, destroy or pass on, by hand or by each character's own item rules.
--   local loot = require('lu_loot')(is_ours)   then call loot() about four times a second

local mq = require('mq')
local hailstone = require('hailstone')

local OP_OFFER, OP_ANSWER = 0x140a, 0x140b
local OP_NEXT_ZONE = 0x4c44                       -- OP_ZoneServerInfo: another zone starts
-- An offer: its number, who dropped it, the coin, how many items; then the items, 150 bytes each.
local HEAD, ROW = 86, 150
-- An answer is 75 bytes: the offer's number, the item's place in it, the item, what to do, a name (only for passing on).
local ANSWER = '<I2i2I2I4Bc64'
local GOT_IT, PASS = -2, 9
local ACTION = { Keep = 1, Sell = 2, Tribute = 3, Bank = 4, Vault = 5, Destroy = 6 }
local ORDER = { 'Keep', 'Sell', 'Tribute', 'Bank', 'Vault', 'Destroy' }
local DONE = { Keep = 'Kept', Sell = 'Sold', Tribute = 'Tributed', Bank = 'Banked', Vault = 'Vaulted', Destroy = 'Destroyed' }
local WAITS_MS = 20 * 60 * 1000

local GOLD, GREEN, RED, BLUE = { 0.95, 0.79, 0.38 }, { 0.45, 0.85, 0.45 }, { 0.95, 0.42, 0.36 }, { 0.50, 0.72, 1 }
local COLOR = { Keep = GREEN, Sell = GOLD, Tribute = BLUE, Bank = BLUE, Vault = BLUE, Destroy = RED }
local LOOK = {
    { 'WindowBg', 0.05, 0.07, 0.12, 0.96 }, { 'PopupBg', 0.06, 0.08, 0.14, 0.98 }, { 'Border', 0.55, 0.47, 0.28, 0.8 },
    { 'TitleBg', 0.09, 0.11, 0.18, 1 }, { 'TitleBgActive', 0.17, 0.17, 0.22, 1 }, { 'FrameBg', 0.12, 0.15, 0.23, 1 },
    { 'FrameBgHovered', 0.19, 0.23, 0.33, 1 }, { 'CheckMark', 0.95, 0.79, 0.38, 1 }, { 'Button', 0.17, 0.20, 0.29, 1 },
    { 'ButtonHovered', 0.42, 0.36, 0.20, 1 }, { 'ButtonActive', 0.55, 0.47, 0.25, 1 }, { 'Header', 0.24, 0.23, 0.22, 1 },
    { 'HeaderHovered', 0.33, 0.29, 0.19, 1 }, { 'HeaderActive', 0.42, 0.36, 0.20, 1 }, { 'Separator', 0.55, 0.47, 0.28, 0.5 },
    { 'TableHeaderBg', 0.12, 0.14, 0.20, 1 }, { 'TableRowBgAlt', 1, 1, 1, 0.03 }, { 'Tab', 0.12, 0.14, 0.20, 1 },
    { 'TabHovered', 0.42, 0.36, 0.20, 1 }, { 'TabSelected', 0.33, 0.29, 0.19, 1 },
}
local SETTINGS = {
    { 'auto', false, 'Keep everything automatically', 'Loot without a rule is kept at once. Your rules still come first.' },
    { 'sell', false, 'Always sell all', 'Loot without a rule is sold at once. Items you want and your rules still come first.' },
    { 'open', true, 'Open when loot needs a decision' },
    { 'close', true, 'Close when everything is decided' },
    { 'sound', false, 'Beep when loot needs a decision' },
}

return function(is_ours)
    local rows, history, queue = {}, {}, {}
    local shown, opened_itself, alert = false, false, false
    local saved, save = {}, false                 -- each character's settings and rules, by name
    local mine, mine_for                          -- this character's
    local coming = {}                             -- just kept, perhaps not in the bags yet
    local search = ''
    local items, zones, by_id, want_items         -- what drops on the server (lu_items.lua), read when first asked for
    local looking, found = '', {}
    local bound, old_window = nil, false          -- the commands held while playing here; Hailstone's own window was opened
    local place, hinted = nil, false              -- where the small bar or the window goes next; the hint was given
    local file = loadfile(mq.configDir .. '/loot.lua')
    if file then
        local good, t = pcall(file)
        if good and type(t) == 'table' then saved = t end
    end

    local function load_mine(name)
        local t = saved[name]
        if type(t) ~= 'table' then t = { auto = t == true } end
        if type(t.rules) ~= 'table' then t.rules = {} end
        if type(t.wanted) ~= 'table' then t.wanted = {} end
        for _, s in ipairs(SETTINGS) do if t[s[1]] == nil then t[s[1]] = s[2] end end
        saved[name], mine, mine_for = t, t, name
    end

    local function text(data, at) return data:sub(at, at + 63):match('^[^\0]*') end

    local function read_offer(data)
        if #data < HEAD then return nil end
        local offer = string.unpack('<I2', data)
        local count = string.unpack('<I4', data, 83)
        if #data ~= HEAD + count * ROW then return nil end
        local items = {}
        for i = 0, count - 1 do
            local at = HEAD + i * ROW + 1
            local item, icon, n, slot, bonus, favor, lore = string.unpack('<I4I4I4I4BI4B', data, at)
            items[#items + 1] = { offer = offer, slot = slot, item = item, icon = icon, count = math.max(n, 1),
                name = text(data, at + 22), from = text(data, 3), by = text(data, at + 86),
                bonus = bonus ~= 0, favor = favor, lore = lore ~= 0, since = mq.gettime() }
        end
        return offer, items
    end

    local function answer(offer, slot, item, what, name)
        queue[#queue + 1] = string.pack(ANSWER, offer, slot, 0, item, what, name or '')
    end

    local function note(row, words, color)
        table.insert(history, 1, { words = words, color = color, name = row.name, count = row.count, from = row.from,
            item = row.item, icon = row.icon, at = mq.gettime() })
        history[101] = nil
    end

    -- Nobody can carry a lore item twice: such a one stays in the list, to be sold.
    local function have_lore(row)
        local it = mq.TLO.FindItem('=' .. row.name)
        return it() ~= nil and (row.lore or it.Lore() == true)
    end

    local function decide(row, what, why)
        if row.done then return end
        if what == 'Keep' and have_lore(row) then
            print('You already have ' .. row.name .. ', and you can only carry one.')
            return
        end
        answer(row.offer, row.slot, row.item, ACTION[what])
        row.done = true
        note(row, DONE[what] .. (why or ''), COLOR[what])
        if what == 'Keep' then coming[#coming + 1] = { item = row.item, count = row.count, at = mq.gettime() } end
    end

    local function pass(row, to)
        if row.done then return end
        answer(row.offer, row.slot, row.item, PASS, to:sub(1, 63))
        row.done = true
        note(row, 'Passed to ' .. to, BLUE)
    end

    local function rule_of(item) return mine and mine.rules[tostring(item)] end

    -- The wanted list. An item's Enchanted and Legendary versions have its number plus one or two million.
    local function wanted(item) return mine and mine.wanted[tostring(item % 1000000)] end

    local function set_wanted(e, on)
        mine.wanted[tostring(e.item % 1000000)] = on and { name = e.name, icon = e.icon, found = 0 } or nil
        save = true
    end

    local function set_rule(item, name, icon, what, limit)
        mine.rules[tostring(item)] = what and { name = name, icon = icon, what = what, limit = limit or 0 } or nil
        save = true
    end

    -- What happens to a drop by itself: its rule, or "always sell all", or "keep everything". nil: the player decides.
    local function by_itself(row)
        if wanted(row.item) then                  -- (before any rule)
            if (mq.TLO.Me.FreeInventory() or 0) == 0 or have_lore(row) then return nil end
            return 'Keep', ' (wanted)'
        end
        local rule, what = rule_of(row.item), nil
        if rule and ACTION[rule.what] then
            what = rule.what
            if what == 'Keep' and (rule.limit or 0) > 0 then
                local have, now = mq.TLO.FindItemCount('=' .. row.name)() or 0, mq.gettime()
                for _, c in ipairs(coming) do if c.item == row.item and now - c.at < 5000 then have = have + c.count end end
                if have >= rule.limit then what = 'Sell' end
            end
        elseif mine.sell then what = 'Sell'
        elseif mine.auto then what = 'Keep' end
        if what == 'Tribute' and row.favor == 0 then return nil end
        if what == 'Keep' and ((mq.TLO.Me.FreeInventory() or 0) == 0 or have_lore(row)) then return nil end
        return what, rule and ' (rule)' or ' (automatic)'
    end

    local function sweep()
        local now, left = mq.gettime(), {}
        for _, r in ipairs(rows) do
            if not r.done and now - r.since < WAITS_MS then left[#left + 1] = r
            elseif not r.done then note(r, 'Expired', RED) end
        end
        if #left == 0 and #rows > 0 and mine and mine.close and opened_itself and not mine.mini then shown = false end
        rows = left
        left = {}
        for _, c in ipairs(coming) do if now - c.at < 5000 then left[#left + 1] = c end end
        coming = left
    end

    -- ---------------------------------------------------------------- the window

    -- The game's own pictures: sheets of six by six, 40 pixels each in 256, counted down the columns from 500 on.
    local sheets = {}
    local function picture(icon, size)
        local n = icon - 500
        local sheet, tex = n // 36 + 1, nil
        if n >= 0 then
            if sheets[sheet] == nil then sheets[sheet] = mq.CreateTexture('uifiles/default/dragitem' .. sheet .. '.dds') or false end
            tex = sheets[sheet] and sheets[sheet]:GetTextureID()
        end
        if not tex then ImGui.Dummy(size, size) return end
        local u, v = (n % 36) // 6 * 40 / 256, (n % 36) % 6 * 40 / 256
        ImGui.Image(tex, ImVec2(size, size), ImVec2(u, v), ImVec2(u + 40 / 256, v + 40 / 256))
    end

    -- Words stand in the middle of a row as high as its picture.
    local drop = 0
    local function middle() ImGui.SetCursorPosY(ImGui.GetCursorPosY() + drop) end

    local function colored(color, words) ImGui.TextColored(color[1], color[2], color[3], 1, words) end

    local function inspect(item) hailstone.inspect_item(item) end

    -- The picture and the name: both open the item's own window.
    local function item_cells(r, size, hint)
        ImGui.TableNextColumn()
        picture(r.icon or 0, size)
        if ImGui.IsItemClicked() then inspect(r.item) end
        if ImGui.IsItemHovered() then ImGui.SetTooltip('Click to inspect ' .. r.name:gsub('%%', '%%%%')) end
        ImGui.TableNextColumn()
        middle()
        ImGui.Text(r.name)
        if ImGui.IsItemClicked() then inspect(r.item) end
        if ImGui.IsItemHovered() then ImGui.SetTooltip(hint) end
        if r.wanted then ImGui.SameLine() colored(GREEN, 'WANTED') end
        if r.lore then ImGui.SameLine() colored(GOLD, 'LORE') end
        if r.bonus then ImGui.SameLine() colored(GREEN, 'BONUS') end
    end

    local function rule_words(rule)
        if rule.what == 'Keep' and (rule.limit or 0) > 0 then return 'Keep up to ' .. rule.limit .. ', then sell' end
        return 'Always ' .. rule.what:lower()
    end

    local function rule_menu(item, name, icon)
        local rule = rule_of(item)
        for _, what in ipairs(ORDER) do
            if ImGui.MenuItem('Always ' .. what:lower(), rule ~= nil and rule.what == what and (rule.limit or 0) == 0) then
                return true, what, 0
            end
        end
        if ImGui.BeginMenu('Keep only some, then sell') then
            for _, n in ipairs({ 1, 2, 5, 10, 20, 40, 100 }) do
                if ImGui.MenuItem('Up to ' .. n, rule ~= nil and rule.limit == n) then
                    ImGui.EndMenu()
                    return true, 'Keep', n
                end
            end
            ImGui.EndMenu()
        end
        if rule and ImGui.MenuItem('Remove the rule') then return true, nil end
        return false
    end

    local function row_menu(r)
        if ImGui.MenuItem('Inspect') then inspect(r.item) end
        ImGui.Separator()
        ImGui.TextDisabled('This one')
        if ImGui.MenuItem('Put in the bank') then decide(r, 'Bank') end
        if ImGui.MenuItem('Put in the vault') then decide(r, 'Vault') end
        local others = mq.TLO.Me.Grouped() and (mq.TLO.Group.Members() or 0) or 0
        if others > 0 and ImGui.BeginMenu('Pass to') then
            for i = 1, others do
                local name = mq.TLO.Group.Member(i).Name()
                if name and ImGui.MenuItem(name) then pass(r, name) end
            end
            ImGui.EndMenu()
        end
        if ImGui.BeginMenu('Destroy') then
            if ImGui.MenuItem('Yes, destroy it') then decide(r, 'Destroy') end
            ImGui.EndMenu()
        end
        ImGui.Separator()
        ImGui.TextDisabled('From now on')
        local changed, what, limit = rule_menu(r.item, r.name, r.icon)
        if changed then set_rule(r.item, r.name, r.icon, what, limit) end   -- (its rule then takes this one as well)
    end

    local function button(what, tip)
        ImGui.PushStyleColor(ImGuiCol.Text, COLOR[what][1], COLOR[what][2], COLOR[what][3], 1)
        local pressed = ImGui.Button(what)
        ImGui.PopStyleColor()
        if tip and ImGui.IsItemHovered() then ImGui.SetTooltip(tip) end
        return pressed
    end

    local TABLE = ImGuiTableFlags.RowBg | ImGuiTableFlags.BordersInnerH | ImGuiTableFlags.ScrollY
    local FIXED, WIDE = ImGuiTableColumnFlags.WidthFixed, ImGuiTableColumnFlags.WidthStretch

    local function loot_tab(h)
        local now, size = mq.gettime(), h * 1.7
        local w = function(s) return (ImGui.CalcTextSize(s)) end
        if #rows == 0 then ImGui.TextDisabled('No loot is waiting.')
        elseif ImGui.BeginTable('##loot', 6, TABLE, 0, -h * 2.2) then
            ImGui.TableSetupScrollFreeze(0, 1)
            ImGui.TableSetupColumn('##icon', FIXED, size)
            ImGui.TableSetupColumn('Item', WIDE, 3)
            ImGui.TableSetupColumn('Qty', FIXED, w('x1000'))
            ImGui.TableSetupColumn('From', WIDE, 2)
            ImGui.TableSetupColumn('Time', FIXED, w('20:00'))
            ImGui.TableSetupColumn('##buttons', FIXED, w('KeepSellTribute...') + h * 5)
            ImGui.TableHeadersRow()
            for _, r in ipairs(rows) do
                ImGui.PushID(r.offer .. ':' .. r.slot)
                ImGui.TableNextRow()
                r.wanted = wanted(r.item) ~= nil
                item_cells(r, size, 'Click to inspect, right-click for more')
                if ImGui.BeginPopupContextItem('##name') then row_menu(r) ImGui.EndPopup() end
                ImGui.TableNextColumn()
                middle()
                ImGui.Text(r.count > 1 and 'x' .. r.count or '1')
                ImGui.TableNextColumn()
                middle()
                ImGui.TextDisabled(r.by ~= '' and r.from .. ', from ' .. r.by or r.from)
                ImGui.TableNextColumn()
                middle()
                local left = math.max(0, WAITS_MS - (now - r.since)) // 1000
                if r.from == 'Recovered Loot' then ImGui.TextDisabled('soon')   -- (the server does not say how long)
                elseif left < 120 then colored(RED, string.format('%d:%02d', left // 60, left % 60))
                else ImGui.TextDisabled(string.format('%d:%02d', left // 60, left % 60)) end
                ImGui.TableNextColumn()
                if button('Keep') then decide(r, 'Keep') end
                ImGui.SameLine()
                if button('Sell') then decide(r, 'Sell') end
                ImGui.SameLine()
                ImGui.BeginDisabled(r.favor == 0)
                if button('Tribute', 'Give it for ' .. r.favor .. ' tribute favor') then decide(r, 'Tribute') end
                ImGui.EndDisabled()
                ImGui.SameLine()
                if ImGui.Button('...') then ImGui.OpenPopup('##more') end
                if ImGui.IsItemHovered() then ImGui.SetTooltip('Bank, vault, pass on, destroy and rules') end
                if ImGui.BeginPopup('##more') then row_menu(r) ImGui.EndPopup() end
                ImGui.PopID()
            end
            ImGui.EndTable()
        end
        if #rows > 0 then
            local all
            for i, what in ipairs({ 'Keep', 'Sell', 'Tribute' }) do
                if i > 1 then ImGui.SameLine() end
                if ImGui.Button(what .. ' all') then all = what end
            end
            ImGui.SameLine()
            ImGui.TextDisabled('Lost if unanswered for 20 minutes.')
            if all then
                local worthless = 0
                for _, r in ipairs(rows) do
                    if all ~= 'Tribute' or r.favor > 0 then decide(r, all) else worthless = worthless + 1 end
                end
                if worthless > 0 then print(worthless .. ' of your items are worth no tribute and stay in the list.') end
            end
        end
    end

    local function rules_tab(h)
        search = ImGui.InputTextWithHint('##search', 'Search your rules', search)
        local list, q = {}, search:lower()
        for id, rule in pairs(mine.rules) do
            if q == '' or rule.name:lower():find(q, 1, true) then
                list[#list + 1] = { item = tonumber(id), name = rule.name, icon = rule.icon, rule = rule }
            end
        end
        table.sort(list, function(a, b) return a.name == b.name and a.item < b.item or a.name < b.name end)
        if #list == 0 then
            ImGui.TextWrapped(q ~= '' and 'No rule has that name.' or
                'No rules yet. In the Loot tab, press ... beside an item and choose what happens to it from now on.')
        elseif ImGui.BeginTable('##rules', 4, TABLE) then
            local size = h * 1.7
            ImGui.TableSetupColumn('##icon', FIXED, size)
            ImGui.TableSetupColumn('Item', WIDE, 3)
            ImGui.TableSetupColumn('Rule', WIDE, 2.4)
            ImGui.TableSetupColumn('##remove', FIXED, (ImGui.CalcTextSize('Remove')) + h)
            for _, r in ipairs(list) do
                ImGui.PushID(r.item)
                ImGui.TableNextRow()
                item_cells(r, size, 'Click to inspect')
                ImGui.TableNextColumn()
                ImGui.PushStyleColor(ImGuiCol.Text, COLOR[r.rule.what][1], COLOR[r.rule.what][2], COLOR[r.rule.what][3], 1)
                local pressed = ImGui.Button(rule_words(r.rule) .. '##rule')
                ImGui.PopStyleColor()
                if pressed then ImGui.OpenPopup('##change') end
                if ImGui.IsItemHovered() then ImGui.SetTooltip('Click to change') end
                if ImGui.BeginPopup('##change') then
                    local changed, what, limit = rule_menu(r.item, r.name, r.icon)
                    if changed then set_rule(r.item, r.name, r.icon, what, limit) end
                    ImGui.EndPopup()
                end
                ImGui.TableNextColumn()
                if ImGui.Button('Remove') then set_rule(r.item) end
                ImGui.PopID()
            end
            ImGui.EndTable()
        end
    end

    local function history_tab(h)
        if #history == 0 then ImGui.TextDisabled('Nothing yet. This starts new each time you start Hailstone.') return end
        if ImGui.BeginTable('##history', 5, TABLE) then
            local now, size = mq.gettime(), h * 1.7
            ImGui.TableSetupColumn('##icon', FIXED, size)
            ImGui.TableSetupColumn('Item', WIDE, 3)
            ImGui.TableSetupColumn('What', WIDE, 2)
            ImGui.TableSetupColumn('From', WIDE, 2)
            ImGui.TableSetupColumn('When', FIXED, (ImGui.CalcTextSize('59 min ago')))
            for i, e in ipairs(history) do
                ImGui.PushID(i)
                ImGui.TableNextRow()
                item_cells({ item = e.item, icon = e.icon, name = e.count > 1 and e.name .. ' x' .. e.count or e.name }, size, 'Click to inspect')
                ImGui.TableNextColumn()
                middle()
                colored(e.color, e.words)
                ImGui.TableNextColumn()
                middle()
                ImGui.TextDisabled(e.from)
                ImGui.TableNextColumn()
                middle()
                local ago = (now - e.at) // 60000
                ImGui.TextDisabled(ago < 1 and 'now' or ago < 60 and ago .. ' min ago' or (ago // 60) .. ' h ago')
                ImGui.PopID()
            end
            ImGui.EndTable()
        end
    end

    local function load_items()
        items, zones, by_id = {}, {}, {}
        local good, data = pcall(require, 'lu_items')
        if not good or type(data) ~= 'string' then return end
        for line in data:gmatch('[^\n]+') do
            local item, icon, name, from = line:match('^(%d+)\t(%d+)\t([^\t]*)\t(.*)$')
            if item then
                local e = { item = tonumber(item), icon = tonumber(icon), name = name, low = name:lower(), from = from }
                items[#items + 1], by_id[e.item] = e, e
            elseif line:sub(1, 2) == 'Z\t' then
                for zone in line:sub(3):gmatch('[^\t]+') do zones[#zones + 1] = zone end
            end
        end
    end

    -- Names that begin with the words first, then those that have them anywhere.
    local function look_up()
        local q, first, second = looking:lower():match('^%s*(.-)%s*$'), {}, {}
        found = {}
        if #q < 2 then return end
        for _, e in ipairs(items) do
            local at = e.low:find(q, 1, true)
            if at == 1 then first[#first + 1] = e elseif at then second[#second + 1] = e end
        end
        for _, l in ipairs({ first, second }) do
            table.sort(l, function(a, b) return a.low == b.low and a.item < b.item or a.low < b.low end)
            for _, e in ipairs(l) do found[#found + 1] = e end
        end
    end

    local CHANCE = { c = 'common', u = 'uncommon', r = 'rare' }
    local function sources(e)
        if e.lines then return e.lines end
        e.lines = {}
        for how, zone, who in e.from:gmatch('(%a)(%d+):([^;]+)') do
            e.lines[#e.lines + 1] = who .. ', ' .. (zones[tonumber(zone)] or '?') .. ' (' .. CHANCE[how] .. ')'
        end
        return e.lines
    end

    local function find_tab(h)
        if not items then
            want_items = true
            ImGui.TextDisabled('Reading the list of items...')
            return
        end
        local words, changed = ImGui.InputTextWithHint('##find', 'Type part of an item\'s name', looking)
        if changed then looking = words look_up() end
        local list, searching = found, #looking:match('^%s*(.-)%s*$') >= 2
        if searching then
            ImGui.SameLine()
            ImGui.TextDisabled(#found > 60 and 'First 60 of ' .. #found or #found .. ' found')
        else
            list = {}
            for id, w in pairs(mine.wanted) do
                local e = by_id[tonumber(id)] or { item = tonumber(id), icon = w.icon, name = w.name, low = w.name:lower(), from = '' }
                list[#list + 1] = e
            end
            table.sort(list, function(a, b) return a.low < b.low end)
            colored(GOLD, 'Items you want')
            if #list == 0 then
                ImGui.TextWrapped('None yet. Search for an item and press Want it: when it drops for you, it is kept at once and you are told.')
                return
            end
        end
        if searching and #found == 0 then
            ImGui.TextWrapped('Nothing that drops in an open zone has that name. Quest rewards, crafted and sold items are not listed.')
            return
        end
        if ImGui.BeginTable('##found', 3, TABLE) then
            local size = h * 1.7
            ImGui.TableSetupColumn('##icon', FIXED, size)
            ImGui.TableSetupColumn('Item', WIDE, 1)
            ImGui.TableSetupColumn('##want', FIXED, (ImGui.CalcTextSize('Stop looking')) + h)
            for i = 1, math.min(#list, 60) do
                local e = list[i]
                local w = wanted(e.item)
                ImGui.PushID(e.item)
                ImGui.TableNextRow()
                item_cells(e, size, 'Click to inspect')
                if w and (w.found or 0) > 0 then ImGui.SameLine() colored(GREEN, 'found ' .. w.found) end
                for _, line in ipairs(sources(e)) do ImGui.TextDisabled(line) end
                ImGui.TableNextColumn()
                if ImGui.Button(w and 'Stop looking' or 'Want it') then set_wanted(e, not w) end
                ImGui.PopID()
            end
            ImGui.EndTable()
        end
    end

    local function setting(s)
        local value, changed = ImGui.Checkbox(s[3], mine[s[1]])
        if s[4] and ImGui.IsItemHovered() then ImGui.SetTooltip(s[4]) end
        if changed and s[1] == 'sell' and value then ImGui.OpenPopup('##sellall')   -- (a sale cannot be undone: ask first)
        elseif changed then
            mine[s[1]], save = value, true
            if s[1] == 'auto' and value then mine.sell = false end                  -- (one or the other)
        end
        if s[1] == 'sell' and ImGui.BeginPopup('##sellall') then
            ImGui.Text('Sell everything that drops for ' .. mine_for .. ' from now on?')
            ImGui.Text('That includes gear, spells and quest items. A sale cannot be undone.')
            ImGui.TextDisabled('Items you want and items with a rule are left out.')
            if #rows > 0 then colored(GOLD, 'The ' .. #rows .. ' waiting now will be sold as well.') end
            if ImGui.Button('Yes, sell everything') then
                mine.sell, mine.auto, save = true, false, true
                ImGui.CloseCurrentPopup()
            end
            ImGui.SameLine()
            if ImGui.Button('No') then ImGui.CloseCurrentPopup() end
            ImGui.EndPopup()
        end
    end

    local function minimize(on)
        local x, y = ImGui.GetWindowPos()
        mine.mini, place, save = on, { x, y }, true
    end

    local function draw_window(h)
        ImGui.SetNextWindowSize(h * 44, h * 21, ImGuiCond.FirstUseEver)
        ImGui.SetNextWindowSizeConstraints(h * 38, h * 13, h * 140, h * 120)
        local title = #rows > 0 and 'Legacy Unbound Loot (' .. #rows .. ')' or 'Legacy Unbound Loot'
        local stay, visible = ImGui.Begin(title .. '###legacy-unbound-loot2', true, ImGuiWindowFlags.NoCollapse)
        if visible then
            local x, y = ImGui.GetCursorPosX(), ImGui.GetCursorPosY()
            ImGui.SetCursorPosX(x + (ImGui.GetContentRegionAvail()) - (ImGui.CalcTextSize('Minimize')) - h * 0.7)
            if ImGui.SmallButton('Minimize') then minimize(true) end
            ImGui.SetCursorPosX(x)
            ImGui.SetCursorPosY(y)
            if ImGui.BeginTabBar('##tabs') then
                if ImGui.BeginTabItem('Loot') then
                    setting(SETTINGS[1])
                    ImGui.SameLine()
                    setting(SETTINGS[2])
                    loot_tab(h)
                    ImGui.EndTabItem()
                end
                if ImGui.BeginTabItem('Find item') then find_tab(h) ImGui.EndTabItem() end
                if ImGui.BeginTabItem('Rules') then rules_tab(h) ImGui.EndTabItem() end
                if ImGui.BeginTabItem('History') then history_tab(h) ImGui.EndTabItem() end
                if ImGui.BeginTabItem('Settings') then
                    for _, s in ipairs(SETTINGS) do setting(s) end
                    ImGui.TextDisabled('Saved for ' .. mine_for .. ' on this computer.')
                    ImGui.EndTabItem()
                end
                ImGui.EndTabBar()
            end
        end
        ImGui.End()
        if not stay then
            shown = false
            if not hinted then
                hinted = true
                print('The loot window is closed. /myloot opens it again, or the EQ button > Plugins > Legacy Unbound Loot.')
            end
        end
    end

    -- Minimized: a small bar that says how much is waiting. A click makes it the window again; its edge moves it.
    local function draw_bar()
        if ImGui.Begin('###legacy-unbound-loot-bar', nil, ImGuiWindowFlags.NoTitleBar | ImGuiWindowFlags.AlwaysAutoResize) then
            local color = #rows > 0 and GOLD or { 0.75, 0.75, 0.75 }
            ImGui.PushStyleColor(ImGuiCol.Text, color[1], color[2], color[3], 1)
            local pressed = ImGui.Button('Loot (' .. #rows .. ')###loot')
            ImGui.PopStyleColor()
            if ImGui.IsItemHovered() then ImGui.SetTooltip('Click to open the loot window. Drag the edge to move this.') end
            if pressed then minimize(false) end
        end
        ImGui.End()
    end

    local function draw()
        if not shown or not mine or mq.TLO.EverQuest.GameState() ~= 'INGAME' or not is_ours() then return end
        local colors = 0
        for _, c in ipairs(LOOK) do
            if ImGuiCol[c[1]] then ImGui.PushStyleColor(ImGuiCol[c[1]], c[2], c[3], c[4], c[5]) colors = colors + 1 end
        end
        local _, h = ImGui.CalcTextSize('M')
        drop = h * 0.35
        if place then ImGui.SetNextWindowPos(place[1], place[2], ImGuiCond.Always) place = nil end
        if mine.mini then draw_bar() else draw_window(h) end
        ImGui.PopStyleColor(colors)
    end

    -- Without the permission to draw there is no window, and nothing is answered.
    if not pcall(mq.imgui.init, 'legacy-unbound-loot', draw) then return function() end end

    hailstone.on_packet('zone', 'in', OP_OFFER, function(_, data)
        if not is_ours() then return nil end
        local good, offer, items = pcall(read_offer, data)
        if not good or not offer then return nil end
        answer(offer, GOT_IT, 0, 0)
        for i = #rows, 1, -1 do if rows[i].offer == offer then table.remove(rows, i) end end
        for _, r in ipairs(items) do rows[#rows + 1] = r end
        return nil
    end)
    -- The next zone offers again what still waits there, with new numbers.
    hailstone.on_packet('world', 'in', OP_NEXT_ZONE, function()
        rows, queue = {}, {}
        return nil
    end)

    -- /myloot, and /nmsloot as well. (/loot is the game's own: no script can have it.)
    local function command(word)
        if not is_ours() then print('This loot window is only for Legacy Unbound.') return end
        word = tostring(word or ''):lower()
        if word == 'hide' or word == 'close' then shown = false return end
        if shown and not (mine and mine.mini) and word ~= 'show' and word ~= 'open' then shown = false return end
        if mine and mine.mini then mine.mini, save = false, true end
        shown, opened_itself = true, false
    end
    local entry = true
    -- Hailstone's own loot window stays empty here. Its entry in the EQ menu asks the server for its list: then this
    -- window opens and that one is closed.
    hailstone.on_packet('zone', 'out', 0x1411, function(_, data)
        if is_ours() and #data == 16 and string.unpack('<I4', data) == 7 then old_window = true end
        return nil
    end)

    return function()
        if not is_ours() then
            for name in pairs(bound or {}) do pcall(mq.unbind, name) end
            bound = nil
            return
        end
        if not bound then
            bound = {}
            for _, name in ipairs({ '/myloot', '/luloot', '/nmsloot' }) do bound[name] = pcall(mq.bind, name, command) or nil end
        end
        if old_window then
            old_window = false
            mq.cmd('/loot hide')
            command('show')
        end
        if entry then
            entry = nil
            pcall(hailstone.menu, 'Legacy Unbound Loot', '/luloot show')
        end
        if want_items and not items then load_items() end
        local me = mq.TLO.Me.CleanName()
        if me and me ~= mine_for then load_mine(me) end
        if mine then
            for _, r in ipairs(rows) do
                if not r.done then
                    local what, why = by_itself(r)
                    if what then
                        decide(r, what, why)
                        local w = wanted(r.item)
                        if w and r.done then
                            w.found, save = (w.found or 0) + r.count, true
                            print('Wanted item found: ' .. r.name .. ' from ' .. r.from .. '. Keeping it.')
                            mq.cmd('/popup Wanted item found: ' .. r.name)
                            mq.cmd('/beep')
                        end
                    elseif not r.told then r.told, alert = true, true end
                end
            end
            if alert then
                alert = false
                if mine.open and not shown then shown, opened_itself = true, true end
                if mine.sound then mq.cmd('/beep') end
            end
            sweep()
        end
        local now = queue
        queue = {}
        for _, a in ipairs(now) do hailstone.send_packet('zone', OP_ANSWER, a) end
        if save then
            save = false
            mq.pickle('loot.lua', saved)
        end
    end
end
