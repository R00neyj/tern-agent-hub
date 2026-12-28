--!strict
-- 모든 세션의 에이전트를 pane(canvas 블록) 하나에 모아 보여줌

local ui = tern.ui
local OWNER = "agent-hub"
-- Tern이 에이전트로 분류하지 않는, 일반 셸에서 직접 실행한 CLI
local CLIS = { claude = true, codex = true, agy = true, omp = true, gemini = true, opencode = true }
local ICONS: { [string]: string } = {
	claude = "app-claude", codex = "app-codex", omp = "app-omp",
	agy = "provider:google-antigravity", antigravity = "provider:google-antigravity",
}
local ORDER = { "waiting_input", "working", "done", "idle", "exited" }
local LABEL: { [string]: string } = {
	waiting_input = "응답 필요", working = "작업 중", done = "완료", idle = "대기 중", exited = "종료됨",
}

type Row = {
	pane: number, state: string, title: string, agent: string, model: string,
	place: string, message: string, time: string,
}

local last = ""
local since: { [number]: { state: string, at: number } } = {}

local function clip(s: string?, n: number): string
	local text = string.gsub(s or "", "%s+", " ")
	local len = utf8.len(text)
	if len and len > n then
		return string.sub(text, 1, (utf8.offset(text, n + 1) :: number) - 1) .. "…"
	end
	return text
end

local function cli_of(line: string): string?
	local first = string.match(line, "^%s*(%S+)") or ""
	local name = string.lower(string.match(first, "([^/\\]+)$") or first)
	name = string.gsub(name, "%.%a+$", "")
	return if CLIS[name] then name else nil
end

local function ago(ms: number): string
	local m = math.floor(ms / 60000)
	if m < 1 then return "방금" end
	if m < 60 then return string.format("%d분 전", m) end
	return string.format("%d시간 전", m // 60)
end

local function collect(cx: WindowCx): { Row }
	local place: { [number]: string } = {}
	local sessions = cx.session:sessions()
	for _, s in sessions do
		for i, tab in s.tabs do
			place[tab] = if #sessions > 1 then string.format("%s · 탭 %d", s.name, i) else string.format("탭 %d", i)
		end
	end
	local agents: { [number]: AgentBlock } = {}
	for _, a in cx.agents:list() do agents[a.pane] = a end
	local rows: { Row }, alive = {}, {}
	for _, p in cx.session:panes() do
		local a = agents[p.pane]
		local line = if p.running then p.running.line else ""
		local cli = if a then nil else cli_of(line)
		if a or cli then
			local state: string = if a then a.state elseif p.busy then "working" else "idle"
			if state == "idle" and p.alert then state = "done" end
			local seen = since[p.pane]
			if seen == nil or seen.state ~= state then
				seen = { state = state, at = tern.now() }
				since[p.pane] = seen
			end
			alive[p.pane] = true
			local name = string.match(line, "acp%s+(%S+)") or cli or cli_of(if a then a.command or "" else "") or "agent"
			table.insert(rows, {
				pane = p.pane,
				state = state,
				title = clip(if p.title ~= "" then p.title else name, 80),
				agent = clip(name, 20),
				model = if a and a.model then a.model else "",
				place = if p.parked then "치워둠" elseif p.tab then place[p.tab] or "" else "",
				message = clip(if a then a.last_message else nil, 160),
				time = ago(tern.now() - seen.at),
			})
		end
	end
	for pane in since do
		if not alive[pane] then since[pane] = nil end
	end
	return rows
end

local function row_view(r: Row): Node
	local meta = r.agent
	if r.model ~= "" then meta ..= " · " .. r.model end
	local id = string.format("%.0f", r.pane)
	return ui.el("div", {
		key = "p" .. id, class = "ah-row", attrs = { role = "button" }, actions = { click = "go=" .. id },
	}, {
		ui.node("avatar", { variant = "square", size = "sm", text = r.agent, icon = ICONS[r.agent] }),
		ui.el("div", { class = "ah-body" }, {
			ui.el("div", { class = "ah-title", text = r.title }),
			ui.el("div", { class = "ah-sub", text = if r.message ~= "" then r.message else LABEL[r.state] }),
			ui.el("div", { class = "ah-meta", text = meta }),
		}),
		ui.el("div", { class = "ah-side" }, {
			ui.el("div", { text = r.time }),
			ui.el("div", { text = r.place }),
		}),
	})
end

local function build(rows: { Row }): Node
	local groups: { [string]: { Row } } = {}
	for _, r in rows do
		groups[r.state] = groups[r.state] or {}
		table.insert(groups[r.state], r)
	end
	local bar, legend, body = {}, {}, {}
	for _, s in ORDER do
		local g = groups[s]
		if g then
			for _ in g do table.insert(bar, ui.el("span", { class = "ah-seg ah-" .. s })) end
			table.insert(legend, ui.el("span", { class = "ah-key ah-" .. s }, {
				ui.el("span", { class = "ah-dot" }),
				ui.el("b", { text = tostring(#g) }),
				ui.el("span", { text = LABEL[s] }),
			}))
			local list = { ui.el("div", { class = "ah-head" }, {
				ui.el("span", { text = LABEL[s] }), ui.el("span", { text = tostring(#g) }),
			}) }
			for _, r in g do table.insert(list, row_view(r)) end
			table.insert(body, ui.el("section", { key = s, class = "ah-group" }, list))
		end
	end
	if #rows == 0 then
		table.insert(body, ui.el("div", { class = "ah-empty", text = "실행 중인 에이전트 없음" }))
	end
	return ui.el("div", { class = "ah" }, {
		ui.el("div", { class = "ah-top" }, {
			ui.el("span", { text = "에이전트" }), ui.el("span", { class = "ah-total", text = tostring(#rows) }),
		}),
		ui.el("div", { class = "ah-bar" }, bar),
		ui.el("div", { class = "ah-legend" }, legend),
		ui.el("div", { class = "ah-list" }, body),
		ui.el("div", { class = "ah-foot" }, {
			ui.el("span", { text = "클릭하면 해당 위치로 이동" }),
			ui.el("span", { class = "ah-new", text = "+ 새 에이전트", attrs = { role = "button" }, actions = { click = "new" } }),
		}),
	})
end

local function hubs(cx: WindowCx): { number }
	local out = {}
	for _, c in cx.canvas:list() do
		if c.owner == OWNER then table.insert(out, c.pane) end
	end
	return out
end

local function refresh(cx: WindowCx)
	local panes = hubs(cx)
	if #panes == 0 then
		last = ""
		return
	end
	local rows = collect(cx)
	local key = tern.json.encode({ rows = tern.json.array(rows), panes = tern.json.array(panes) })
	if key == last then return end
	last = key
	for _, pane in panes do cx.canvas:set(pane, { view = build(rows) }) end
end

tern.command({
	id = "open",
	title = "Agent Hub 열기",
	description = "에이전트 모아보기 pane을 열고, 이미 열려 있으면 그쪽으로 이동",
	icon = "sparkle",
	keys = { "ctrl+alt+shift+z" },
	run = function(cx)
		local open = hubs(cx)[1]
		if open then
			cx.layout:focus(open)
			return
		end
		local _, err = cx.canvas:open({ title = "Agent Hub", view = build(collect(cx)), dir = "right", ratio = 0.32 })
		if err then cx:toast("error", "Agent Hub를 열지 못함", err) end
	end,
})

tern.on("canvas_action", function(ev, cx)
	if ev.act == "new" then
		cx:command("new_agent_block")
		return true
	end
	local pane = tonumber(ev.value or string.match(ev.act, "^go=(%d+)$") or "")
	local info = if pane then cx.session:pane(pane) else nil
	if not pane or not info then return false end
	if info.parked then cx.layout:unpark(pane) else cx.layout:focus(pane) end
	return true
end)

for _, name in { "agent_state", "agent_finished", "pane_closed", "focus", "title" } do
	(tern.on :: any)(name, function(_ev: any, cx: WindowCx) refresh(cx) end)
end

-- 이벤트가 없는 일반 셸 CLI와 경과 시간은 주기적으로 갱신함
local function tick(cx: WindowCx?)
	tern.timer(2000, tick)
	if cx then refresh(cx) end
end
tick(nil)
