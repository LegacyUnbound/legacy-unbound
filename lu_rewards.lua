-- Legacy Unbound's reward window: the armor of a Serpent's Spine quest, the weapon and the charm shard of a trial. The server
-- sends what can be chosen as the text of a message window; this shows it with pictures and sends back the number of the choice.
-- The server checks every choice and keeps what was not chosen, so closing the window loses nothing.
--   local rewards = require('lu_rewards')(is_ours)   then call rewards() about four times a second

local mq = require('mq')
local hailstone = require('hailstone')

local OP_TEXT, OP_ANSWER = 0x575b, 0x08a6         -- OP_OnLevelMessage, OP_PopupResponse
local OP_NEXT_ZONE = 0x4c44                       -- OP_ZoneServerInfo: another zone starts
local HERE, SHOW = 6291000, 6291001               -- "this window is here", "show what waits"
local GOLD = { 0.95, 0.79, 0.38 }
local LOOK = {
    { 'WindowBg', 0.05, 0.07, 0.12, 0.96 }, { 'Border', 0.55, 0.47, 0.28, 0.8 }, { 'TitleBg', 0.09, 0.11, 0.18, 1 },
    { 'TitleBgActive', 0.17, 0.17, 0.22, 1 }, { 'Button', 0.17, 0.20, 0.29, 1 }, { 'ButtonHovered', 0.42, 0.36, 0.20, 1 },
    { 'ButtonActive', 0.55, 0.47, 0.25, 1 }, { 'Header', 0.33, 0.29, 0.19, 1 }, { 'HeaderHovered', 0.33, 0.29, 0.19, 1 },
    { 'HeaderActive', 0.42, 0.36, 0.20, 1 }, { 'Separator', 0.55, 0.47, 0.28, 0.5 },
}

return function(is_ours)
    local groups, more, picked = {}, 0, nil
    local open, top, front = false, false, false
    local queue, asked = {}, nil                  -- numbers to send; when the last choice was sent
    local by_command = false                      -- asked for by hand: then "nothing waits" is said
    local greet_at, bound, entry = nil, false, true
    local greeted = false

    -- The message's text; nil when it is not one of these.
    local function read_text(data)
        local pos = 1
        local function words()
            local n = string.unpack('<I4', data, pos)
            local s = data:sub(pos + 4, pos + 3 + n)
            pos = pos + 4 + n
            return s:match('^[^\0]*')
        end
        words()
        local text = words()
        words() words()
        local _, _, _, popup = string.unpack('<BBI4I4', data, pos)
        return popup == HERE and text or nil
    end

    local function read_groups(text)
        local list, left = {}, 0
        for line in (text .. '<br>'):gmatch('(.-)<[Bb][Rr]>') do
            local title = line:match('^G|(.+)$')
            local number, label, things = line:match('^O|(%d+)|([^|]*)|(.*)$')
            if title then list[#list + 1] = { title = title, options = {} }
            elseif number and #list > 0 then
                local o = { number = tonumber(number), label = label, title = list[#list].title, items = {} }
                for item, icon, name in things:gmatch('(%d+),(%d+),([^~]*)') do
                    local before = o.items[#o.items]
                    if before and before.item == tonumber(item) then before.count = before.count + 1
                    else o.items[#o.items + 1] = { item = tonumber(item), icon = tonumber(icon), name = name, count = 1 } end
                end
                table.insert(list[#list].options, o)
            else left = tonumber(line:match('^M|(%d+)$')) or left end
        end
        return list, left
    end

    local function take(text)
        asked = nil
        groups, more = read_groups(text)
        local old = picked and picked.number
        picked = nil
        for _, g in ipairs(groups) do for _, o in ipairs(g.options) do if o.number == old then picked = o end end end
        if #groups > 0 then
            picked = picked or groups[1].options[1]
            front = not open
            open, top = true, true
        else
            open = false
            if by_command then print('No rewards are waiting for you.') end
        end
        by_command = false
    end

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

    local function golden(words)
        ImGui.PushStyleColor(ImGuiCol.Text, GOLD[1], GOLD[2], GOLD[3], 1)
        ImGui.TextWrapped(words)
        ImGui.PopStyleColor()
    end

    local function draw_choices(h)
        for i, g in ipairs(groups) do
            if i > 1 then ImGui.Dummy(1, h * 0.5) end
            golden(g.title)
            for _, o in ipairs(g.options) do
                local _, pressed = ImGui.Selectable(o.label .. '##' .. o.number, picked == o)
                if pressed then picked = o end
            end
        end
        if more > 0 then
            ImGui.Dummy(1, h * 0.5)
            ImGui.TextDisabled('More after this one.')
        end
    end

    local function draw_items(h)
        if not picked then ImGui.TextDisabled('Choose a reward on the left.') return end
        golden(picked.label)
        ImGui.TextDisabled('You receive (click for its stats):')
        ImGui.Dummy(1, h * 0.3)
        local size = h * 2.4
        for i, it in ipairs(picked.items) do
            ImGui.PushID(i)
            picture(it.icon, size)
            if ImGui.IsItemClicked() then hailstone.inspect_item(it.item) end
            if ImGui.IsItemHovered() then ImGui.SetTooltip('Click to see its stats') end
            ImGui.SameLine()
            ImGui.SetCursorPosY(ImGui.GetCursorPosY() + h * 0.7)
            ImGui.Text(it.count > 1 and it.name .. ' x' .. it.count or it.name)
            if ImGui.IsItemClicked() then hailstone.inspect_item(it.item) end
            if ImGui.IsItemHovered() then ImGui.SetTooltip('Click to see its stats') end
            ImGui.PopID()
        end
    end

    local function draw()
        if not open or mq.TLO.EverQuest.GameState() ~= 'INGAME' or not is_ours() then return end
        local colors = 0
        for _, c in ipairs(LOOK) do
            if ImGuiCol[c[1]] then ImGui.PushStyleColor(ImGuiCol[c[1]], c[2], c[3], c[4], c[5]) colors = colors + 1 end
        end
        local _, h = ImGui.CalcTextSize('M')
        ImGui.SetNextWindowPos(h * 20, h * 7, ImGuiCond.FirstUseEver)
        ImGui.SetNextWindowSize(h * 40, h * 24, ImGuiCond.FirstUseEver)
        if front then front = false pcall(ImGui.SetNextWindowFocus) end
        ImGui.SetNextWindowSizeConstraints(h * 32, h * 16, h * 120, h * 100)
        local stay, visible = ImGui.Begin('Choose your reward###legacy-unbound-rewards', true, ImGuiWindowFlags.NoCollapse)
        if visible then
            ImGui.BeginChild('##choices', h * 14, -h * 2.4, true)
            if top then ImGui.SetScrollY(0) top = false end
            draw_choices(h)
            ImGui.EndChild()
            ImGui.SameLine()
            ImGui.BeginChild('##items', 0, -h * 2.4, true)
            draw_items(h)
            ImGui.EndChild()
            local waiting = asked ~= nil and mq.gettime() - asked < 5000
            ImGui.BeginDisabled(waiting or picked == nil)
            if ImGui.Button('Claim' .. (picked and ' ' .. picked.label or '') .. '###claim') and picked and not waiting then
                queue[#queue + 1], asked = picked.number, mq.gettime()
            end
            ImGui.EndDisabled()
            ImGui.SameLine()
            if ImGui.Button('Later') then open = false end
            ImGui.SameLine()
            if asked and not waiting then ImGui.TextDisabled('The server has not answered. Try again.')
            else ImGui.TextDisabled('One from each list. /lurewards opens this again.') end
        end
        ImGui.End()
        ImGui.PopStyleColor(colors)
        if not stay then open = false end
    end

    -- Without the permission to draw there is no window: the server is never told of one, and its links in chat stay.
    if not pcall(mq.imgui.init, 'legacy-unbound-rewards', draw) then return function() end end

    hailstone.on_packet('zone', 'in', OP_TEXT, function(_, data)
        if not is_ours() then return nil end
        local good, text = pcall(read_text, data)
        if not good or not text then return nil end
        take(text)
        return true                               -- shown here, so not as a message as well
    end)
    -- Each zone has to be told that this window is here.
    hailstone.on_packet('world', 'in', OP_NEXT_ZONE, function()
        greeted, greet_at, open, asked, queue = false, nil, false, nil, {}
        return nil
    end)

    return function()
        if not is_ours() then
            if bound then pcall(mq.unbind, '/lurewards') bound = false end
            return
        end
        if not bound then
            bound = true
            pcall(mq.bind, '/lurewards', function()
                if is_ours() then queue[#queue + 1], by_command = SHOW, true end
            end)
        end
        if entry then
            entry = false
            pcall(hailstone.menu, 'Legacy Unbound Rewards', '/lurewards')
        end
        if mq.TLO.EverQuest.GameState() ~= 'INGAME' then greet_at = nil return end
        local now = mq.gettime()
        if not greeted then
            greet_at = greet_at or now + 2000
            if now >= greet_at then
                greeted = true
                table.insert(queue, 1, HERE)
            end
        end
        local send = queue
        queue = {}
        for _, number in ipairs(send) do hailstone.send_packet('zone', OP_ANSWER, string.pack('<I4I4', 0, number)) end
    end
end
