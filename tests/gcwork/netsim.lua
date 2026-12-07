-- Simulations of the sdc_net send queue with fake controllers and a fake clock,
-- shared by test_netlanes.lua (asserts) and by the before/after measurement
-- (tools: lua netsim.lua <scripts dir> [old sdc_net.lua]).
-- netsim.new(net_file, scripts_dir) -> sim { net, pc(), tick(), frozen... }
local M = {}

local T = 1000.0
function M.clock() return T end

function M.new(net_file, dir)
    package.path = dir .. "/?.lua;" .. package.path
    os.clock = function() return T end
    print = function() end
    FName = function(s) return s end
    local sim = { loops = {}, pcs = {} }
    LoopInGameThreadWithDelay = function(ms, fn) sim.loops[#sim.loops + 1] = { ms = ms, fn = fn }; return #sim.loops end
    package.loaded["sdc_config"] = nil
    package.loaded["sdc_session"] = nil
    local ue = require("sdc_ue")
    sim.ue = ue
    sim.net = assert(loadfile(net_file))()
    function sim.pc(name, addr)
        local pc = { got = {}, at = {}, alive = true, frozen = false, conn = { rt = 1.0, alive = true } }
        sim.pcs[#sim.pcs + 1] = pc
        function pc:IsValid() return self.alive end
        function pc:GetAddress() return addr end
        function pc:GetFName() return { ToString = function() return name end } end
        function pc:GetFullName() return "BP_PlayerController_C /Game/X." .. name end
        function pc:GetPropertyValue(n) if n == "NetConnection" then return self.conn end end
        local function rec(self, msg) self.got[#self.got + 1] = msg; self.at[#self.at + 1] = T end
        pc.ClientMessage, pc.ServerExecRPC = rec, rec
        local conn = pc.conn
        function conn:IsValid() return self.alive end
        function conn:GetPropertyValue(n) if n == "LastReceiveTime" then return self.rt end end
        return pc
    end
    function sim.tick(n, dt)
        for _ = 1, n do
            T = T + (dt or 0.05)
            for _, p in ipairs(sim.pcs) do if not p.frozen then p.conn.rt = p.conn.rt + (dt or 0.05) end end
            for _, l in ipairs(sim.loops) do l.fn() end
        end
    end
    function sim.now() return T end
    return sim
end

-- reliable bunches a message takes (the same rule as sdc_net's cost)
local function bunches(msg) return 1 + #msg / 1100 end
M.bunches = bunches
local function kind_of(msg) return msg:match("^SDC1|([A-Z0-9_]+)|") end
M.kind_of = kind_of

-- A 10 s stalled client, then recovery. Per second of traffic to that client:
-- snapshots ROSTER x2, ENV, ITEMS x2, UIDS, LOOK of 2 players, PTOOLS, QS,
-- PRJCAP; events WLOOT x4, TURSTATE, DXP; movement PSTATE 2 players x4,
-- PPOS 2 players x2, VSTATE x2; NPC payloads (paired) AIM x5.
function M.stall(net_file, dir, freeze_s)
    freeze_s = freeze_s or 10
    local sim = M.new(net_file, dir)
    local net = sim.net
    local pc = sim.pc("BP_PlayerController_C_1", 1001)
    local roster_n, peak_q = 0, 0
    local last_roster
    local function second()
        for i = 1, 2 do roster_n = roster_n + 1; last_roster = "r" .. roster_n; net.send_to(pc, "ROSTER", last_roster, string.rep("x", 100)) end
        net.send_to(pc, "ENV", string.format("%.2f", T), "clear", "")
        for i = 1, 2 do net.send_to(pc, "ITEMS", string.rep("a=1.0;", 60) .. i) end
        net.send_to(pc, "UIDS", string.rep("u", 300))
        net.send_to(pc, "LOOK", 1, string.rep("l", 1200)); net.send_to(pc, "LOOK", 2, string.rep("l", 1200))
        net.send_to(pc, "PTOOLS", "bino", "0.5"); net.send_to(pc, "QS", string.rep("q", 400)); net.send_to(pc, "PRJCAP", "1")
        for i = 1, 4 do net.send_to(pc, "WLOOT", "c" .. roster_n .. "_" .. i, "r") end
        net.send_to(pc, "TURSTATE", "t,1,2,3,0"); net.send_to(pc, "DXP", "str", "0.5")
        for step = 1, 4 do
            for id = 1, 2 do net.send_to(pc, "PSTATE", id, string.rep("s", 60) .. step) end
            if step % 2 == 0 then for id = 1, 2 do net.send_to(pc, "PPOS", id, 1, 2, 3 + step) end end
            if step % 2 == 0 then net.send_to(pc, "VSTATE", "*", "v1,2,3") end
            for _ = 1, 5 do net.send_to(pc, "AIM", "x") end   -- paired payloads, 5 per quarter second would be 20/s: use 5/s below
            sim.tick(5, 0.05)
            peak_q = math.max(peak_q, net.queued_count())
        end
    end
    -- AIM x5 per quarter second is too much; thin it to 5 a second
    local real_second = second
    second = function()
        local sendm = net.send_to
        local n = 0
        net.send_to = function(p, kind, ...)
            if kind == "AIM" then n = n + 1; if n % 4 ~= 1 then return true end end
            return sendm(p, kind, ...)
        end
        real_second()
        net.send_to = sendm
    end
    sim.tick(40, 0.05)
    for _ = 1, 3 do second() end            -- normal play before
    local got0, t0 = #pc.got, sim.now()
    pc.frozen = true
    for _ = 1, freeze_s do second() end
    local during, win = 0, 0
    local cum = 0
    for i = got0 + 1, #pc.got do
        cum = cum + bunches(pc.got[i])
        during = during + 1
    end
    win = cum
    local qlen = net.queued_count()
    -- recovery: the player is heard again, the traffic goes on as before
    pc.frozen = false
    local t1 = sim.now()
    local current_at, empty_at
    local seen_last = false
    local g1 = #pc.got
    local extra = 0
    for step = 1, 4000 do
        if step % 20 == 1 and step < 40 then second() end   -- the game goes on for 2 s more (2 x 20 ticks)
        sim.tick(1, 0.05)
        if not current_at then
            for i = g1 + 1, #pc.got do
                if kind_of(pc.got[i]) == "ROSTER" and pc.got[i]:find("|" .. last_roster .. "|", 1, true) then current_at = sim.now() - t1 end
            end
        end
        if not empty_at and net.queued_count() == 0 and step > 45 then empty_at = sim.now() - t1; break end
    end
    local delivered_after = #pc.got - g1
    local rosters = 0
    for i = got0 + 1, #pc.got do if kind_of(pc.got[i]) == "ROSTER" then rosters = rosters + 1 end end
    return { sent_while_frozen = during, bunches_while_frozen = win, queue_at_end_of_freeze = qlen, peak_queue = peak_q,
             until_current = current_at, until_empty = empty_at, delivered_after = delivered_after, rosters = rosters, sim = sim, pc = pc }
end

-- A world snapshot burst to a client, 0.1 s later the player's own action:
-- answers JMC (open container), WBDOOR c (a door), NOTE, RLNOTE. Latency of
-- each answer = delivery - submit.
function M.action(net_file, dir)
    local sim = M.new(net_file, dir)
    local net = sim.net
    local pc = sim.pc("BP_PlayerController_C_1", 1001)
    sim.tick(40, 0.05)
    -- the burst: a world snapshot 150 x 1.2 KB + 40 small + the usual state
    for i = 1, 150 do net.send_to(pc, "WLOOTS", string.rep("w", 1200) .. i) end
    for i = 1, 40 do net.send_to(pc, "WRDOOR", "door" .. i, "1") end
    net.send_to(pc, "ROSTER", "a", "b"); net.send_to(pc, "ENV", "1.0", "clear", ""); net.send_to(pc, "ITEMS", string.rep("i", 500))
    sim.tick(2, 0.05)
    local sub, t = {}, sim.now()
    local from = #pc.got
    local function ask(kind, tag, ...) sub[tag] = { t = sim.now() }; net.send_to(pc, kind, tag, ...) end
    ask("JMC", "jmc1", "box7", "add,1,2"); ask("JMC", "jmc2", "box7", "cnt,1,5")
    sub.door = { t = sim.now() }; net.send_to(pc, "WBDOOR", "c", "door1 1,2,3 1 - -")
    ask("NOTE", "note", "ok", "", "1,1,1", "2.0")
    ask("RLNOTE", "rl", "30", "40", "10", "0")
    local lat = {}
    for i = from + 1, #pc.got do
        local k = kind_of(pc.got[i])
        local tag = (k == "JMC" and pc.got[i]:match("|(jmc%d)|")) or (k == "WBDOOR" and "door") or (k == "NOTE" and "note") or (k == "RLNOTE" and "rl")
        if tag and sub[tag] and not lat[tag] then lat[tag] = pc.at[i] - sub[tag].t end
    end
    for step = 1, 1200 do
        sim.tick(1, 0.05)
        for i = from + 1, #pc.got do
            local m = pc.got[i]
            local tag = m:match("|(jmc%d)|") or m:match("|(note)|") or m:match("|(rl)|")
            local k = kind_of(m)
            if k == "JMC" then tag = m:match("|(jmc%d)|") elseif k == "WBDOOR" then tag = "door" elseif k == "NOTE" then tag = "note" elseif k == "RLNOTE" then tag = "rl" else tag = nil end
            if tag and not lat[tag] then lat[tag] = pc.at[i] - sub[tag].t end
        end
        from = #pc.got
        if net.queued_count() == 0 then break end
    end
    -- order of delivery among the answers (JMC 1 before JMC 2)
    local order = {}
    for i, m in ipairs(pc.got) do
        local k = kind_of(m)
        if k == "JMC" then order[#order + 1] = m:match("|(jmc%d)|") end
    end
    return { latency = lat, order = order, burst_done = sim.now() - t, sim = sim, pc = pc }
end

if arg and arg[0] and arg[0]:find("netsim") then
    local dir = arg[1]
    local old = arg[2]
    for _, v in ipairs({ { "BEFORE (old sdc_net)", old }, { "AFTER  (new sdc_net)", dir .. "/sdc_net.lua" } }) do
        if v[2] then
            local s = M.stall(v[2], dir)
            print = io.write
            io.write(v[1], "\n")
            io.write(string.format("  stalled 10 s: sent into the frozen client %d msgs = %.0f bunches; queue at the end of the freeze %d; peak queue %d\n",
                s.sent_while_frozen, s.bunches_while_frozen, s.queue_at_end_of_freeze, s.peak_queue))
            io.write(string.format("  after it is heard again: ROSTER copies delivered over the whole stall %d; current (latest ROSTER) after %s s; queue empty after %s s; %d msgs delivered\n",
                s.rosters, tostring(s.until_current and string.format("%.2f", s.until_current)), tostring(s.until_empty and string.format("%.2f", s.until_empty)), s.delivered_after))
            local a = M.action(v[2], dir)
            local keys = { "jmc1", "jmc2", "door", "note", "rl" }
            local out = {}
            for _, k in ipairs(keys) do out[#out + 1] = string.format("%s %s s", k, a.latency[k] and string.format("%.2f", a.latency[k]) or "never") end
            io.write("  world burst (150 x 1.2 KB + 40) then the player's action, answer latency: ", table.concat(out, ", "), "\n")
        end
    end
end

return M
