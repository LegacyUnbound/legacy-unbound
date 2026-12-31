-- Legacy Unbound: lets Hailstone log in to the Legacy Unbound server, and shows its guide (#guide) in a window.
--
-- Hailstone sends its login to the game world the moment the login server says yes, with a greeting of its own for
-- servers made for Hailstone. Legacy Unbound closes the connection on some of those logins. This add-on holds that one
-- message for ten seconds and takes the greeting out, so that it looks like the original client's.
--
-- Only for Legacy Unbound: on every other server it does nothing. It never stores, shows or changes the account or the
-- key in the message. scripts/config/legacy-unbound/last_login.lua keeps times and sizes of the last login only, to
-- find out what went wrong when one fails.

local mq = require('mq')
local hs = require('hailstone')

local WORLD    = 'Legacy Unbound'
local WAIT_MS  = 10000
local OP_LOGIN = 0x7a09   -- OP_SendLoginInfo
local ZONING   = 189      -- the byte that says "this is a zone change"
local HELLO    = 128      -- Hailstone's greeting stands after this many bytes
local HELLO_N  = 48       -- and is this long; the original client sends zeros there

local held, send_at, sent_at
local ours                -- the message as this script sends it: that one is let through
local logged_in = false   -- a login of this connection was seen here
local notes = { wait_ms = WAIT_MS, answers = {} }
local changed = false

-- The world being logged in to. When Hailstone cannot say, nothing is held.
local function is_ours()
    local s = hs.server()
    local w = s and s.world
    return w ~= nil and w:find(WORLD, 1, true) ~= nil
end

hs.on_packet('world', 'out', OP_LOGIN, function(_, data)
    if ours and data == ours then ours = nil return nil end
    logged_in = true
    if #data >= ZONING and data:byte(ZONING) == 1 then return nil end   -- between two zones: at once
    if not is_ours() then return nil end
    notes = { wait_ms = WAIT_MS, answers = {} }
    sent_at = nil
    local none = string.rep('\0', HELLO_N)
    if #data >= HELLO + HELLO_N and data:sub(HELLO + 1, HELLO + HELLO_N) ~= none then
        data = data:sub(1, HELLO) .. none .. data:sub(HELLO + HELLO_N + 1)
        notes.greeting_removed = true
    end
    notes.size = #data
    held, send_at = data, mq.gettime() + WAIT_MS
    return true                                  -- hold it
end)

hs.on_packet('world', 'in', 0, function(opcode, data)
    if not logged_in then
        -- The world answers a login this script never saw: it started too late to hold it.
        logged_in = true
        if is_ours() then notes.too_late, changed = true, true end
    end
    if sent_at and #notes.answers < 12 then
        notes.answers[#notes.answers + 1] =
            string.format('%d ms: 0x%04x, %d bytes', mq.gettime() - sent_at, opcode, #data)
        changed = true
    end
    return nil                                   -- always let it through
end)

-- The guide. Saying #guide makes the server send a page as a message window. This shows the page in a window of its own
-- instead, with every page listed beside it. The words and the list are the server's: nothing here has to change with them.
local OP_PAGE, OP_ANSWER = 0x575b, 0x08a6   -- OP_OnLevelMessage, OP_PopupResponse
local FIRST, CLOSE = 6290000, 6290099       -- a page's buttons ask for the page after it, or close
local ASK = 6290100                         -- asks for a page without its links in chat: they are in the window
local GOLD = '#FFD700'
local guide = { open = false, page = 0, list = {}, last = 0 }

-- "* name" lines name pages; the gold lines are headings.
local function read_lines(text)
    local lines = {}
    for raw in (text:gsub('\r?\n', ' ') .. '<br>'):gmatch('(.-)<[Bb][Rr]%s*/?>') do
        local color = raw:match("<font color=['\"](#%x%x%x%x%x%x)['\"]")
        local words = raw:gsub('<[^<>]*>', '')
        local line = { text = words, name = words:match('^%* (.+)$'), head = color == GOLD }
        if color then
            line.color = { tonumber(color:sub(2, 3), 16) / 255, tonumber(color:sub(4, 5), 16) / 255, tonumber(color:sub(6, 7), 16) / 255 }
        end
        lines[#lines + 1] = line
    end
    while #lines > 0 and lines[#lines].text == '' do lines[#lines] = nil end
    return lines
end

-- The message's title, text and next page; nil when it is not the guide's.
local function read_page(data)
    local pos = 1
    local function words()
        local n = string.unpack('<I4', data, pos)
        local s = data:sub(pos + 4, pos + 3 + n)
        pos = pos + 4 + n
        return s:match('^[^\0]*')
    end
    local title, text = words(), words()
    words() words()                              -- the two buttons' names
    local _, _, _, popup, no = string.unpack('<BBI4I4I4', data, pos)
    if no ~= CLOSE or popup < FIRST or popup >= CLOSE then return nil end
    return title, text, popup - FIRST
end

local function take_page(title, text, following)
    local lines = read_lines(text)
    if following == 1 then                       -- the contents (its last line is about the message window)
        if #lines > 0 and lines[#lines].text:find('^Next Page reads on') then lines[#lines] = nil end
        guide.contents = { title = title, lines = lines }
        guide.list, guide.last = {}, 0
        for _, l in ipairs(lines) do
            if l.head then guide.list[#guide.list + 1] = { head = l.text }
            elseif l.name then
                guide.last = guide.last + 1
                guide.list[#guide.list + 1] = { page = guide.last, name = l.name }
            end
        end
        if guide.quiet then                      -- (asked for only to fill the list)
            guide.quiet, guide.asked = nil, nil
            if guide.page == -1 then guide.page = guide.last end
            return
        end
    end
    guide.page = following == 0 and (guide.last > 0 and guide.last or -1) or following - 1
    guide.title, guide.lines, guide.top, guide.open, guide.asked = title, lines, true, true, nil
    if not guide.contents then guide.quiet, guide.ask = true, 0 end
end

local function go(page)
    if page == 0 and guide.contents then
        guide.page, guide.title, guide.lines, guide.top = 0, guide.contents.title, guide.contents.lines, true
    else
        guide.ask = page
    end
end

local function page_named(name)
    for _, e in ipairs(guide.list) do if e.page and e.name == name then return e.page end end
end

local function draw_text(line)
    if line.color then ImGui.PushStyleColor(ImGuiCol.Text, line.color[1], line.color[2], line.color[3], 1) end
    ImGui.TextWrapped(line.text)
    if line.color then ImGui.PopStyleColor() end
end

local function draw_guide()
    if not guide.open or mq.TLO.EverQuest.GameState() ~= 'INGAME' then return end
    local _, row = ImGui.CalcTextSize('M')
    ImGui.SetNextWindowSize(row * 50, row * 32, ImGuiCond.FirstUseEver)
    ImGui.SetNextWindowSizeConstraints(row * 30, row * 16, row * 200, row * 150)
    local open, visible = ImGui.Begin('Legacy Unbound Guide###legacy-unbound-guide', true)
    if visible then
        local wide = 0
        for _, e in ipairs(guide.list) do wide = math.max(wide, (ImGui.CalcTextSize(e.head or e.name))) end
        if wide > 0 then
            ImGui.BeginChild('##pages', wide + row * 2, 0, true)
            local _, home = ImGui.Selectable('Contents##page0', guide.page == 0)
            if home then go(0) end
            for _, e in ipairs(guide.list) do
                if e.head then
                    ImGui.Dummy(1, row * 0.4)
                    draw_text({ text = e.head, color = { 1, 0.84, 0 } })
                else
                    local _, pressed = ImGui.Selectable(e.name .. '##page' .. e.page, guide.page == e.page)
                    if pressed then go(e.page) end
                end
            end
            ImGui.EndChild()
            ImGui.SameLine()
        end
        ImGui.BeginChild('##right', 0, 0, false)
        ImGui.BeginChild('##words', 0, -row * 2.2, true)
        if guide.top then ImGui.SetScrollY(0) guide.top = nil end
        draw_text({ text = guide.title or '', color = { 1, 0.5, 0 } })
        ImGui.Separator()
        for i, line in ipairs(guide.lines or {}) do
            local page = line.name and page_named(line.name)
            if line.text == '' then ImGui.Dummy(1, row * 0.4)
            elseif page then
                local _, pressed = ImGui.Selectable('> ' .. line.name .. '##line' .. i, false)
                if pressed then go(page) end
            else draw_text(line) end
        end
        ImGui.EndChild()
        if guide.page > 0 then
            if ImGui.Button('< Previous') then go(guide.page - 1) end
            ImGui.SameLine()
        end
        if guide.page >= 0 and guide.page < guide.last then
            if ImGui.Button('Next >') then go(guide.page + 1) end
            ImGui.SameLine()
        end
        if guide.asked and mq.gettime() - guide.asked > 3000 then ImGui.TextDisabled('The server has not answered yet.') end
        ImGui.EndChild()
    end
    ImGui.End()
    if not open then guide.open = false end
end

-- Without the permission to draw, the server's own message window stays.
if pcall(mq.imgui.init, 'legacy-unbound-guide', draw_guide) then
    hs.on_packet('zone', 'in', OP_PAGE, function(_, data)
        if not is_ours() then return nil end
        local good, title, text, following = pcall(read_page, data)
        if not good or not title then return nil end
        take_page(title, text, following)
        return true                              -- shown here, so not a second time
    end)
    -- The EQ button's entry: the page read last, or the contents.
    guide.command = pcall(mq.bind, '/luguide', function()
        if not is_ours() then print('The guide is only on Legacy Unbound.')
        elseif guide.lines then guide.open = true
        else guide.ask = 0 end
    end)
end
local loot = require('lu_loot')(is_ours)
local rewards = require('lu_rewards')(is_ours)
while true do
    loot()
    rewards()
    local now = mq.gettime()
    if guide.command and is_ours() then          -- (no entry for those who play elsewhere)
        guide.command = nil
        pcall(hs.menu, 'Legacy Unbound Guide', '/luguide')
    end
    if guide.ask then
        local page = guide.ask
        guide.ask, guide.asked = nil, now
        hs.send_packet('zone', OP_ANSWER, string.pack('<I4I4', 0, ASK + page))
    end
    if held and now >= send_at then
        local data = held
        held = nil
        sent_at = now
        notes.sent_after_ms = now - (send_at - WAIT_MS)
        ours = data
        hs.send_packet('world', OP_LOGIN, data)
        ours = nil
        changed = true
    end
    if changed then
        changed = false
        mq.pickle('last_login.lua', notes)
    end
    mq.delay((held or guide.open) and 50 or 250)
end