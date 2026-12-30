--!strict
-- 모든 세션의 에이전트를 pane(canvas 블록) 하나에 모아 보여줌

local ui = tern.ui
local OWNER = "agent-hub"
-- Tern이 에이전트로 분류하지 않는, 일반 셸에서 직접 실행한 CLI
local CLIS = { claude = true, codex = true, agy = true, omp = true, gemini = true, opencode = true }
local ICONS: { [string]: string } = {
	claude = "provider:anthropic", codex = "provider:openai", omp = "app-omp",
	agy = "provider:google-antigravity", antigravity = "provider:google-antigravity",
	gemini = "provider:google", opencode = "provider:opencode",
}
-- "claude-p"처럼 프로필을 붙인 이름은 앞부분으로 찾음
local function icon_of(agent: string): string?
	return ICONS[agent] or ICONS[string.match(agent, "^(%a+)[-_]") or ""]
end
local ORDER = { "waiting_input", "working", "done", "idle", "exited" }
local t = tern.i18n.t

type Sub = { name: string, note: string, status: string }

type Row = {
	pane: number, focused: boolean, state: string, title: string, original: string, agent: string, model: string,
	place: string, message: string, preview: string, activity: string, time: string,
	subs: { Sub }, subs_label: string, foldable: boolean, open: boolean,
	tasks_done: number, tasks_total: number, task_now: string,
}

local last = ""
local MOUNT = "side"
local WIDTH = 300
local docked = false
local docked_last = ""
local mounted = false
local last_model: any = nil
local CLOSE_MS = 550
-- hub.css의 패널 전환과 시간, 속도가 같아야 터미널과 패널이 붙어서 움직임
local SLIDE = "transition: margin 0.5s cubic-bezier(0.4, 0, 0.2, 1) !important;"
-- sort는 대기 중인 카드를 끌어 옮겼을 때 at 대신 쓰는 정렬 값. 상태가 바뀌면 없어짐
-- busy는 Tern이 작업 중이라고 알리기 시작한 시각
type Since = { state: string, at: number, sort: number?, busy: number? }
local since: { [number]: Since } = {}
-- 다시 불러와도 경과 시간이 이어지도록 상태가 바뀔 때마다 저장함
do
	local saved: any = tern.kv.get("since")
	if type(saved) == "table" then
		for id, v in saved do
			local pane = tonumber(id)
			if pane and type(v) == "table" and v.state and v.at then since[pane] = { state = v.state, at = v.at, sort = v.sort, busy = v.busy } end
		end
	end
end
local function save_since()
	local out: { [string]: any } = {}
	for pane, v in since do out[string.format("%.0f", pane)] = v end
	tern.kv.set("since", out)
end

local function cut(text: string, n: number): string
	local len = utf8.len(text)
	if len and len > n then
		return string.sub(text, 1, (utf8.offset(text, n + 1) :: number) - 1) .. "…"
	end
	return text
end

local function clip(s: string?, n: number): string
	return cut((string.gsub(s or "", "%s+", " ")), n)
end

-- 표의 가로줄(|---|---| 또는 ├──┼──┤)인지
local function is_rule(line: string): boolean
	if string.find(line, "^%s*|[%s|:%-]*$") then return true end
	for _, mark in { "┌", "├", "└", "╭", "╰", "╞", "╘", "╒" } do
		if string.find(line, "^%s*" .. mark) and not string.find(line, "%w") then return true end
	end
	return false
end

-- "| 가 | 나 |" 또는 "│ 가 │ 나 │"의 칸. 표의 줄이 아니면 nil
local function cells_of(line: string): { string }?
	local inner = string.match(line, "^%s*│(.*)$")
	local bar = if inner then "│" else "|"
	inner = inner or string.match(line, "^%s*|(.*)$")
	if not inner then return nil end
	local cells = string.split(inner, bar)
	for i, cell in cells do cells[i] = string.match(cell, "^%s*(.-)%s*$") or "" end
	if #cells > 1 and cells[#cells] == "" then table.remove(cells) end
	return cells
end

-- 표를 그릴 수 없는 곳에서는 선을 빼고 칸을 "가 · 나"로 이음
local function without_tables(s: string): string
	local out = {}
	for _, line in string.split(s, "\n") do
		local cells = cells_of(line)
		if is_rule(line) then continue end
		if cells then
			local filled = {}
			for _, cell in cells do
				if cell ~= "" then table.insert(filled, cell) end
			end
			line = table.concat(filled, " · ")
		end
		table.insert(out, line)
	end
	return table.concat(out, "\n")
end

-- 화면에서 읽은 선 글자 묶음을 Markdown 표로 바꿈. 표가 아니면 모양이 유지되도록 코드 블록으로 감쌈
local function redraw(block: { string }): string
	local rules, wide, divided = 0, 0, false
	for _, line in block do
		local cells = cells_of(line)
		if is_rule(line) then rules += 1 elseif cells then wide = math.max(wide, #cells) else wide = -math.huge end
		-- 상자 그림에는 없고 표에만 있는 교차점
		if string.find(line, "┼", 1, true) or string.find(line, "╪", 1, true) then divided = true end
	end
	if not divided or wide < 2 then return "```\n" .. table.concat(block, "\n") .. "\n```" end
	-- 줄마다 가로줄이 있는 표(위, 제목 아래, 끝을 빼고도 있음)는 가로줄 사이의 여러 줄이 한 행임
	local joined, rows, fresh = rules > 3, {}, true
	for _, line in block do
		local cells = cells_of(line)
		if is_rule(line) then
			fresh = true
		elseif cells then
			if fresh or not joined then
				table.insert(rows, table.create(wide, ""))
				fresh = false
			end
			local row = rows[#rows]
			for i, cell in cells do
				if cell ~= "" then row[i] = (if row[i] == "" then "" else row[i] .. " ") .. string.gsub(cell, "|", "\\|") end
			end
		end
	end
	local out = {}
	for i, row in rows do
		table.insert(out, "| " .. table.concat(row, " | ") .. " |")
		if i == 1 then table.insert(out, "|" .. string.rep("---|", wide)) end
	end
	return table.concat(out, "\n")
end

local function with_drawings(s: string): string
	local out, block, fenced = {}, {}, false
	local function flush()
		if #block > 0 then table.insert(out, "\n" .. redraw(block) .. "\n") end
		block = {}
	end
	for _, line in string.split(s, "\n") do
		if string.find(line, "^%s*```") then fenced = not fenced end
		-- 선 글자(U+2500~U+257F)는 모두 E2 94 또는 E2 95로 시작함
		if not fenced and string.find(line, "\226[\148\149]") then
			table.insert(block, line)
		else
			flush()
			table.insert(out, line)
		end
	end
	flush()
	return table.concat(out, "\n")
end

-- 목록 한 줄에 보이도록 Markdown 기호를 뺌
local function plain(s: string?): string
	local text = string.gsub("\n" .. without_tables(s or ""), "\n%s*#+%s+", "\n")
	text = string.gsub(text, "%*%*", "")
	return (string.gsub(string.gsub(text, "`+", ""), "^%s+", ""))
end

-- 줄바꿈은 살리고 빈 줄만 없앰
local function excerpt(s: string?, n: number): string
	local text = string.gsub(plain(s), "[ \t\r]+", " ")
	text = string.gsub(text, "\n%s*\n", "\n")
	return cut((string.gsub(text, "%s+$", "")), n)
end

-- 답변 끝에 붙는 "·" 줄과 그 아래 소요 시간, 토큰 수 줄을 뺌
local function without_stats(s: string?): string
	local text = string.gsub("\n" .. (s or ""), "\n%s*·%s*\n[^\n]*%s*$", "")
	return (string.gsub(text, "^%s+", ""))
end

-- 마지막 답변이 통계뿐이면(/rename 같은 명령) 그 앞의 실제 답변을 찾음
local replies: { [number]: { raw: string, text: string } } = {}
local function reply_of(cx: WindowCx, a: AgentBlock): string
	local raw = a.last_message or ""
	local text = without_stats(raw)
	if text ~= "" or raw == "" then return text end
	local known = replies[a.pane]
	if known and known.raw == raw then return known.text end
	local ok, messages = pcall(function() return (cx.agents :: any):transcript(a.pane, { last = 10 }) end)
	if ok and type(messages) == "table" then
		for i = #messages, 1, -1 do
			if messages[i].role == "assistant" then
				text = without_stats(messages[i].text)
				if text ~= "" then break end
			end
		end
	end
	replies[a.pane] = { raw = raw, text = text }
	return text
end

local function cli_of(line: string): string?
	local first = string.match(line, "^%s*(%S+)") or ""
	local name = string.lower(string.match(first, "([^/\\]+)$") or first)
	name = string.gsub(name, "%.%a+$", "")
	return if CLIS[name] then name else nil
end

-- "acp claude"와, 복원된 채팅의 "acp --resume claude:<세션 id>"에서 에이전트 이름을 찾음. 모르는 이름이면 옵션이 아닌 첫 단어를 씀
local function acp_of(line: string): string?
	local rest = string.match(line, "%f[%w]acp%s+(.*)$")
	if not rest then return nil end
	for word in string.gmatch(rest, "%S+") do
		local name = cli_of(string.match(word, "^(%a[%w_-]+):") or word)
		if name then return name end
	end
	return string.match(rest, "^([^%-%s]%S*)")
end

local function ago(ms: number, working: boolean): string
	local m = math.floor(ms / 60000)
	if m < 1 then return t("time.now") end
	local tail = if working then "_for" else "_ago"
	if m < 60 then return t("time.min" .. tail, { n = m }) end
	return t("time.hour" .. tail, { n = m // 60 })
end

-- Claude Code가 세션마다 남기는 서브에이전트 정보 파일(이름, 완료 여부)만 읽음. 대화 기록은 읽지 않음
local CLAUDE = tern.getenv("CLAUDE_CONFIG_DIR")
	or ((tern.getenv("USERPROFILE") or tern.getenv("HOME") or "") .. "/.claude")
local finished: { [string]: Sub } = {}
-- 사용자가 직접 접거나 편 상태. AUTO_OPEN개 이하면 제목 줄 없이 늘 펼침
local folds: { [number]: boolean } = {}
local AUTO_OPEN = 4

local function read_json(path: string): any
	local ok, value = pcall(function() return tern.json.decode(tern.fs.read(path, 65536)) end)
	return if ok and type(value) == "table" then value else nil
end

local function list_dir(path: string): { string }
	local ok, names = pcall(tern.fs.list, path)
	return if ok then names else {}
end

local function claude_sessions(): { any }
	local out = {}
	for _, name in list_dir(CLAUDE .. "/sessions") do
		if string.match(name, "^%d+%.json$") then
			local s = read_json(CLAUDE .. "/sessions/" .. name)
			if s and s.sessionId and s.cwd and s.name and s.name ~= "" then table.insert(out, s) end
		end
	end
	return out
end

local function running(s: Sub): boolean
	return s.status == "running" or s.status == "pending"
end

-- 일반 셸의 Claude Code: pane 제목에 세션 이름이 들어 있으면 같은 세션으로 봄. 여럿이면 가장 최근 것
local function find_session(title: string, sessions: { any }): any
	local best: any = nil
	for _, s in sessions do
		if string.find(title, s.name, 1, true) and (best == nil or #s.name > #best.name
			or (#s.name == #best.name and (s.updatedAt or 0) > (best.updatedAt or 0))) then
			best = s
		end
	end
	return best
end

-- Tern은 /compact(캐시 만료 전 자동 압축 포함)가 끝난 뒤에도 작업 중으로 알림. Claude Code가 스스로 대기로 적어 두었으면
-- 대기가 시작된 시각을 tern.now() 기준으로 돌려줌. 막 시작한 작업은 기록이 아직 바뀌지 않았을 수 있어 잠시 기다림
local REST_MS = 5000
local function rested_at(session: any, cwd: string?, busy: number): number?
	if not session or session.cwd ~= cwd or session.status ~= "idle" or tern.now() - busy < REST_MS then return nil end
	local ended = tonumber(session.statusUpdatedAt) or os.time() * 1000
	return math.max(busy, tern.now() - math.max(0, os.time() * 1000 - ended))
end

local function file_subs(best: any): { Sub }
	local project = string.gsub(string.gsub(best.cwd, "[\192-\255][\128-\191]*", "-"), "[^%w]", "-")
	local dir = CLAUDE .. "/projects/" .. project .. "/" .. best.sessionId .. "/subagents"
	local out: { Sub } = {}
	for _, name in list_dir(dir) do
		if string.sub(name, -10) == ".meta.json" then
			local path = dir .. "/" .. name
			local sub = finished[path]
			if not sub then
				local meta = read_json(path)
				if meta then
					sub = {
						name = clip(meta.description or meta.agentType or t("row.subagent"), 60),
						note = "",
						status = if meta.finished then "done" else "running",
					}
					if meta.finished then finished[path] = sub end
				end
			end
			if sub then table.insert(out, sub) end
		end
	end
	return out
end

-- Claude Code가 만든 할 일 목록에서 (완료 수, 전체 수, 지금 하는 항목)을 읽음
local function tasks_of(best: any): (number, number, string)
	local dir = CLAUDE .. "/tasks/" .. best.sessionId
	local done, total, now, next_id, next_name = 0, 0, "", math.huge, ""
	for _, name in list_dir(dir) do
		local id = tonumber(string.match(name, "^(%d+)%.json$") or "")
		local task = if id and total < 100 then read_json(dir .. "/" .. name) else nil
		if id and task and task.status then
			total += 1
			if task.status == "completed" then
				done += 1
			elseif task.status == "in_progress" then
				now = task.activeForm or task.subject or ""
			elseif id < next_id then
				next_id, next_name = id, task.subject or ""
			end
		end
	end
	if now == "" and next_name ~= "" then now = t("row.next", { name = next_name }) end
	return done, total, clip(now, 80)
end

-- 패널에서 붙인 이름. pane과 에이전트 종류가 모두 같을 때만 씀
type Alias = { name: string, agent: string }
local function aliases(): { [string]: Alias }
	local saved: any = tern.kv.get("names")
	return if type(saved) == "table" then saved else {}
end

type Tasks = { done: number, total: number, now: string }

-- 건너뛰거나 실패한 항목도 더 할 일이 없으므로 끝난 것으로 셈
local function read_checklist(phases: any): Tasks
	local tasks: Tasks = { done = 0, total = 0, now = "" }
	local waiting = ""
	for _, phase in phases do
		for _, item in phase.items or {} do
			tasks.total += 1
			if item.status == "active" then
				tasks.now = clip(item.text, 80)
			elseif item.status == "pending" then
				if waiting == "" then waiting = clip(item.text, 80) end
			else
				tasks.done += 1
			end
		end
	end
	if tasks.now == "" and waiting ~= "" then tasks.now = t("row.next", { name = waiting }) end
	return tasks
end

-- 입력창 영역만 읽음. root를 정하면 그 노드가 main으로 옴
local function dock_of(cx: WindowCx, pane: number): any
	local ok, surface = pcall(function() return (cx.session :: any):surface(pane, { root = "dock", nodes = 1000 }) end)
	return if ok and type(surface) == "table" then surface.main else nil
end

-- 대화 본문의 할 일 목록. 긴 대화는 읽는 데 수십 ms가 걸리므로 상태나 답변이 바뀌었을 때와, 작업 중에는 10초마다만 읽음
local BODY_MS = 10000
local bodies: { [number]: { key: string, at: number, tasks: Tasks } } = {}
local function body_tasks(cx: WindowCx, a: AgentBlock, state: string): Tasks
	local key = state .. "\n" .. (a.last_message or "")
	local known = bodies[a.pane]
	if known and known.key == key and (state ~= "working" or tern.now() - known.at < BODY_MS) then return known.tasks end
	local ok, surface = pcall(function() return (cx.session :: any):surface(a.pane, { root = "main", nodes = 5000 }) end)
	-- 본문에서는 마지막 것이 최신임
	local latest: any = nil
	local function find(n: any)
		if type(n) ~= "table" then return end
		if n.k == "checklist" and n.p and type(n.p.phases) == "table" then latest = n.p.phases end
		for _, c in n.c or {} do find(c) end
	end
	if ok and type(surface) == "table" then find(surface.main) end
	local tasks: Tasks = if latest then read_checklist(latest) else { done = 0, total = 0, now = "" }
	bodies[a.pane] = { key = key, at = tern.now(), tasks = tasks }
	return tasks
end

-- Tern 채팅: 입력창 위에 뜨는 서브에이전트 카드와 할 일 목록(checklist)을 읽음
local function chat_info(cx: WindowCx, a: AgentBlock, name: string, state: string): ({ Sub }, Tasks)
	local out: { Sub } = {}
	local tasks: Tasks = { done = 0, total = 0, now = "" }
	local function text_of(n: any, role: string): string?
		if n.p and n.p.role == role then return n.p.text end
		for _, c in n.c or {} do
			local found = text_of(c, role)
			if found then return found end
		end
		return nil
	end
	local function walk(n: any)
		if type(n) ~= "table" then return end
		local p = n.p or {}
		if p.item == "agent" then
			table.insert(out, {
				name = clip(p.ref or text_of(n, "omp.tray.name") or p.aria or t("row.subagent"), 60),
				note = clip(plain(text_of(n, "omp.tray.doing")), 80),
				status = p.status or "done",
			})
			return
		end
		if n.k == "checklist" and type(p.phases) == "table" then
			tasks = read_checklist(p.phases)
			return
		end
		for _, c in n.c or {} do walk(c) end
	end
	walk(dock_of(cx, a.pane))
	-- omp는 입력창 위에, agy는 대화 본문에 목록이 나옴
	if tasks.total == 0 and name ~= "omp" then tasks = body_tasks(cx, a, state) end
	return out, tasks
end

-- 끝난 서브에이전트는 목록에서 빼고 제목의 개수로만 알림
local function unfinished(subs: { Sub }): ({ Sub }, string)
	local shown: { Sub } = {}
	for _, s in subs do
		if s.status ~= "done" then table.insert(shown, s) end
	end
	table.sort(shown, function(x, y)
		if running(x) ~= running(y) then return running(x) end
		return x.name < y.name
	end)
	local ended = #subs - #shown
	return shown, t(if ended == 0 then "row.subs" else "row.subs_done", { n = #subs, done = ended })
end

-- 셸에서 실행한 Codex: 화면 아래쪽에서 마지막 답변, 모델, 승인 대기 여부를 읽음
type Screen = { message: string, model: string, asking: boolean }
local function codex_screen(cx: WindowCx, pane: number): Screen
	local out: Screen = { message = "", model = "", asking = false }
	local ok, read = pcall(function() return (cx.session :: any):read(pane, { lines = 60 }) end)
	local lines = if ok and type(read) == "table" then read.lines else nil
	if type(lines) ~= "table" then return out end
	local first: number? = nil
	for i = #lines, 1, -1 do
		local line = lines[i]
		if out.model == "" then out.model = clip(string.match(line, "^%s*(%S.-) · Context %d") or "", 40) end
		if i > #lines - 15 and string.find(string.lower(line), "enter to confirm", 1, true) then out.asking = true end
		if not first and string.find(line, "^• ") and not string.find(line, "^• Working") then first = i end
	end
	if not first then return out end
	local parts = { (string.gsub(lines[first], "^• ", "")) }
	for i = first + 1, #lines do
		-- 답변의 이어지는 줄은 두 칸 들여 씀
		if string.find(lines[i], "^%S") or string.find(lines[i], "^%s*Worked for ") or string.find(lines[i], " · Context %d") then break end
		table.insert(parts, lines[i])
	end
	out.message = table.concat(parts, "\n")
	return out
end

-- 답변과 같은 기호로 나오지만 답변이 아닌 줄
local NOT_REPLY = { "^Waited for ", "^Waiting for ", "^Agent \"", "^Monitor ", "^Background ", "^%d+ background agents? ", "^[%w_%-:]+%(" }
local MODELS = { "Opus", "Sonnet", "Haiku", "Fable" }
-- 답변의 첫 줄이 화면 밖으로 밀려나면 마지막으로 읽은 답변을 씀
local seen_reply: { [number]: string } = {}

-- 셸에서 실행한 Claude Code: 입력칸 위쪽에서 마지막 답변을, 입력칸 주변에서 모델을 읽음
local function claude_screen(cx: WindowCx, pane: number): Screen
	local out: Screen = { message = seen_reply[pane] or "", model = "", asking = false }
	local ok, read = pcall(function() return (cx.session :: any):read(pane, { lines = 200 }) end)
	local lines = if ok and type(read) == "table" then read.lines else nil
	if type(lines) ~= "table" then return out end
	local box = #lines + 1
	for i = #lines - 1, 2, -1 do
		if string.find(lines[i - 1], "^──") and string.find(lines[i + 1], "^──") then
			box = i - 1
			break
		end
	end
	for i = math.max(1, math.min(box, #lines) - 4), #lines do
		for _, name in MODELS do
			if out.model == "" then out.model = string.match(lines[i], name .. " %d[%d%.]*") or "" end
		end
	end
	-- 허락이나 선택을 묻는 동안에는 입력칸이 없음
	if box > #lines then
		for i = math.max(1, #lines - 8), #lines do
			if string.find(string.lower(lines[i]), "esc to cancel", 1, true) then out.asking = true end
		end
	end
	for i = box - 1, 1, -1 do
		local text = string.match(lines[i], "^● (.*)$") or string.match(lines[i], "^⏺ (.*)$")
		local reply = text ~= nil
		for _, pattern in NOT_REPLY do
			if text and string.find(text, pattern) then reply = false end
		end
		if text and reply then
			local parts = { text }
			for j = i + 1, math.min(box - 1, i + 60) do
				if string.find(lines[j], "^%S") or string.find(lines[j], "^%s*⎿") then break end
				table.insert(parts, lines[j])
			end
			out.message = table.concat(parts, "\n")
			seen_reply[pane] = out.message
			break
		end
	end
	return out
end

-- 탭마다 "세션 · 탭 번호"
local function tab_places(cx: WindowCx): { [number]: string }
	local place: { [number]: string } = {}
	local sessions = cx.session:sessions()
	for _, s in sessions do
		for i, tab in s.tabs do
			place[tab] = (if #sessions > 1 then clip(s.name, 8) .. " · " else "") .. t("row.tab", { n = i })
		end
	end
	return place
end

local function place_of(p: PaneInfo, place: { [number]: string }): string
	return if p.parked then t("row.parked") elseif p.tab then place[p.tab] or "" else ""
end

-- pane으로 열었을 때만 더 보여주는 내용. 사이드 패널에는 넘기지 않음
type Detail = { message: string, full: string, request: string, folder: string }

-- 지금 쓰는 도구를 한 줄로 나타냄. title은 글자이거나 { t = 글자 } 조각의 목록임
local function tool_line(tool: any): string
	if type(tool.intent) == "string" and tool.intent ~= "" then return clip(tool.intent, 160) end
	local title = ""
	if type(tool.title) == "string" then
		title = tool.title
	elseif type(tool.title) == "table" then
		for _, span in tool.title do
			if type(span) == "table" and type(span.t) == "string" then title ..= span.t end
		end
	end
	if title == "" then title = tostring(tool.name or "") end
	if type(tool.target) == "string" and tool.target ~= "" then title ..= " · " .. tool.target end
	return clip(title, 160)
end

-- 마지막으로 보낸 요청과 지금 쓰는 도구. 멈춰 있는 대화는 답변이 바뀔 때만 다시 읽음
type Talk = { key: string, request: string, activity: string }
local talks: { [number]: Talk } = {}
local function talk_of(cx: WindowCx, a: AgentBlock, state: string): Talk
	local key = state .. "\n" .. (a.last_message or "")
	local known = talks[a.pane]
	if known and known.key == key and state ~= "working" then return known end
	-- 요청이 읽은 범위보다 앞에 있으면 전에 읽은 것을 씀
	local talk: Talk = { key = key, request = if known then known.request else "", activity = "" }
	local ok, messages = pcall(function() return cx.agents:transcript(a.pane, { last = 20 }) end)
	if ok and type(messages) == "table" then
		for i = #messages, 1, -1 do
			if messages[i].role == "user" and messages[i].text ~= "" then
				talk.request = clip(plain(messages[i].text), 200)
				break
			end
		end
		local latest = messages[#messages]
		local tool: any = if latest and latest.role == "assistant" and latest.tools then latest.tools[#latest.tools] else nil
		if tool and (state == "working" or (state == "waiting_input" and tool.status ~= "done")) then
			talk.activity = tool_line(tool)
		end
	end
	talks[a.pane] = talk
	return talk
end

local function idle_rank(pane: number): number
	return since[pane].sort or since[pane].at
end

-- details를 넘기면 pane 번호마다 Detail을 채움
local function collect(cx: WindowCx, details: { [string]: Detail }?): { Row }
	local claude = claude_sessions()
	local place = tab_places(cx)
	local names = aliases()
	local agents: { [number]: AgentBlock } = {}
	for _, a in cx.agents:list() do agents[a.pane] = a end
	local rows: { Row }, alive, changed = {}, {}, false
	for _, p in cx.session:panes() do
		local a = agents[p.pane]
		local line = if p.running then p.running.line else ""
		local cli = if a then nil else cli_of(line)
		if a or cli then
			local state: string = if a then a.state elseif p.busy then "working" else "idle"
			local screen = if cli == "codex" then codex_screen(cx, p.pane) elseif cli == "claude" then claude_screen(cx, p.pane) else nil
			if screen and screen.asking then state = "waiting_input" end
			local name = acp_of(line) or acp_of(if a then a.command or "" else "") or cli or cli_of(line) or cli_of((p :: any).program or "") or cli_of(if a then a.command or "" else "") or "agent"
			local session: any = nil
			if name == "claude" then
				-- 명령에 세션 id가 있으면 그 세션, 없으면 제목으로 찾음
				local id = string.match(line, "claude:([%x-]+)")
				for _, s in claude do if s.sessionId == id then session = s end end
				session = session or find_session(p.title, claude)
			end
			local seen = since[p.pane]
			local busy: number?, rested: number? = nil, nil
			if a and state == "working" then
				local began = if seen then seen.busy or (if seen.state == "working" then seen.at else nil) else nil
				-- Tern을 다시 켜면 tern.now()가 0부터 시작하므로, 저장된 시각이 더 클 수 있음
				local from: number = math.min(began or math.huge, tern.now())
				busy, rested = from, rested_at(session, p.cwd, from)
				if rested then state = "idle" end
			end
			if state == "idle" and p.alert then state = "done" end
			if seen == nil or seen.state ~= state then
				-- 끝난 것을 열어 본 것뿐이면 끝난 시각을 그대로 둠
				seen = { state = state, at = if seen and seen.state == "done" and state == "idle" then seen.at else rested or tern.now() }
				since[p.pane] = seen
				changed = true
			end
			if seen.busy ~= busy then
				seen.busy = busy
				changed = true
			end
			alive[p.pane] = true
			local subs: { Sub }, chat: Tasks = {}, { done = 0, total = 0, now = "" }
			if a then subs, chat = chat_info(cx, a, name, state) end
			if #subs == 0 and session then subs = file_subs(session) end
			local tasks_done, tasks_total, task_now = chat.done, chat.total, chat.now
			if session then
				local done, total, now = tasks_of(session)
				if total > 0 then tasks_done, tasks_total, task_now = done, total, now end
			end
			-- 모두 끝난 목록은 지난 작업이므로 표시하지 않음
			if tasks_done == tasks_total then tasks_done, tasks_total = 0, 0 end
			local shown, label = unfinished(subs)
			local foldable = #shown > AUTO_OPEN
			local open = not foldable or folds[p.pane] == true
			-- 복원된 채팅은 제목이 정해지기 전까지 실행 명령이 제목으로 옴
			local titled = p.title ~= "" and p.title ~= line
			local original = clip(if titled then p.title elseif session then session.name else name, 80)
			local alias = names[string.format("%.0f", p.pane)]
			-- 실제 이름이 바뀌었으면 따로 기억할 필요가 없음
			if alias and alias.name == original then
				names[string.format("%.0f", p.pane)] = nil
				tern.kv.set("names", names)
				alias = nil
			end
			local message = if a then reply_of(cx, a) elseif screen then screen.message else ""
			local talk = if a then talk_of(cx, a, state) else nil
			if details then
				details[string.format("%.0f", p.pane)] = {
					message = excerpt(message, 600),
					full = cut(with_drawings(message), 1200),
					request = if talk then talk.request else "",
					folder = clip(string.match(p.cwd or "", "([^/\\]+)[/\\]*$"), 40),
				}
			end
			table.insert(rows, {
				subs = tern.json.array(shown),
				subs_label = label,
				tasks_done = tasks_done,
				tasks_total = tasks_total,
				task_now = task_now,
				foldable = foldable,
				open = open,
				pane = p.pane,
				focused = p.focused == true,
				state = state,
				title = if alias and alias.agent == name then alias.name else original,
				original = original,
				agent = clip(name, 20),
				model = if a and a.model then a.model elseif screen then screen.model else "",
				place = place_of(p, place),
				message = clip(plain(message), 100),
				preview = excerpt(message, 300),
				activity = if talk then talk.activity else "",
				time = ago(tern.now() - seen.at, state == "working"),
			})
		end
	end
	for pane in since do
		if not alive[pane] then since[pane], folds[pane], replies[pane], seen_reply[pane], talks[pane], bodies[pane], changed = nil, nil, nil, nil, nil, nil, true end
	end
	if changed then save_since() end
	-- 끌어서 정한 순서를 앞에 두고, 새로 생긴 에이전트는 뒤에 붙임
	local rank: { [string]: number } = {}
	local saved: any = tern.kv.get("order")
	if type(saved) == "table" then
		for i, id in saved do rank[id] = i end
	end
	local at: { [number]: number } = {}
	for i, r in rows do at[r.pane] = rank[string.format("%.0f", r.pane)] or (100000 + i) end
	table.sort(rows, function(x, y) return at[x.pane] < at[y.pane] end)
	-- 대기 중인 것끼리는 최근에 끝난 것을 위에 둠
	local slots: { number }, idle: { Row } = {}, {}
	for i, r in rows do
		if r.state == "idle" then
			table.insert(slots, i)
			table.insert(idle, r)
		end
	end
	table.sort(idle, function(x, y)
		local a, b = idle_rank(x.pane), idle_rank(y.pane)
		return if a == b then x.pane < y.pane else a > b
	end)
	for i, slot in slots do rows[slot] = idle[i] end
	return rows
end

-- 대기 중인 카드는 놓은 자리의 위아래 카드 사이 값을 줘서 옮김. 새로 끝난 것은 그 위로 올라옴
local function reorder_idle(moved: number, before: number?, rows: { Row })
	local rest: { number } = {}
	for _, r in rows do
		if r.state == "idle" and r.pane ~= moved then table.insert(rest, r.pane) end
	end
	if #rest == 0 then return end
	local at = (if before then table.find(rest, before) else nil) or #rest + 1
	local above, below = rest[at - 1], rest[at]
	since[moved].sort = if not above then idle_rank(below) + 1
		elseif not below then idle_rank(above) - 1
		else (idle_rank(above) + idle_rank(below)) / 2
	save_since()
end

-- 화면이 보낸 "<옮긴 pane>,<바로 뒤에 올 pane 또는 빈 값>"대로 순서를 저장함
local function reorder(value: string, cx: WindowCx)
	local moved, before = string.match(value, "^(%d+),(%d*)$")
	if not moved or moved == before then return end
	local rows = collect(cx)
	for _, r in rows do
		if string.format("%.0f", r.pane) == moved and r.state == "idle" then
			reorder_idle(r.pane, tonumber(before), rows)
			return
		end
	end
	local order: { string } = {}
	for _, r in rows do
		local id = string.format("%.0f", r.pane)
		if id == before then table.insert(order, moved) end
		if id ~= moved then table.insert(order, id) end
	end
	if not table.find(order, moved) then table.insert(order, moved) end
	tern.kv.set("order", tern.json.array(order))
end

local function subs_view(r: Row): Node?
	if #r.subs == 0 then return nil end
	local lines = {}
	if r.foldable then table.insert(lines, ui.el("div", {
		class = "ah-fold" .. (if r.open then " open" else ""),
		attrs = { role = "button" }, actions = { click = string.format("fold=%.0f", r.pane) },
	}, { ui.el("span", { class = "ah-chev", text = "›" }), ui.el("span", { text = r.subs_label }) })) end
	do
		local list = {}
		for _, s in r.subs do
			table.insert(list, ui.el("div", { class = "ah-sub-run " .. s.status }, {
				ui.el("span", { class = "ah-dot" }), ui.el("span", { class = "ah-title", text = s.name }),
			}))
		end
		table.insert(lines, ui.el("div", { key = "w", class = if r.open then "ah-sub-wrap open" else "ah-sub-wrap" }, {
			ui.el("div", { class = "ah-sub-clip" }, { ui.el("div", { class = "ah-sub-list" }, list) }),
		}))
	end
	return ui.el("div", { class = "ah-subs" }, lines)
end
local function track_view(ratio: number): Node
	local cells = {}
	for i = 1, 20 do
		table.insert(cells, ui.el("i", { class = if i <= math.floor(ratio * 20 + 0.5) then "on" else "" }))
	end
	return ui.el("div", { class = "ah-track" }, cells)
end

-- 상태마다 봐야 할 것 하나만 강조함. 응답 필요, 완료: 답변 / 작업 중: 요청과 지금 쓰는 도구 / 나머지: 답변 한 줄
local function row_view(r: Row, d: Detail): Node
	local id = string.format("%.0f", r.pane)
	local body = {
		ui.el("div", { class = "ah-line" }, {
			ui.el("div", { class = "ah-title", text = r.title }),
			ui.el("div", { class = "ah-edit", text = "✎", title = t("ui.rename"), attrs = { role = "button" }, actions = { click = "rename=" .. id } }),
		}),
	}
	local text = if r.state == "working" and d.request ~= "" then d.request else d.message
	if text ~= "" and (r.state == "waiting_input" or r.state == "done") then
		-- text 안의 줄바꿈은 그려지지 않으므로 줄마다 나눔
		local lines, most = {}, if r.state == "done" then 3 else 6
		for _, line in string.split(text, "\n") do
			if #lines < most then table.insert(lines, ui.el("div", { text = line })) end
		end
		table.insert(body, ui.el("div", { class = "ah-msg" }, lines))
	elseif text ~= "" then
		table.insert(body, ui.el("div", { class = "ah-msg", text = text }))
	end
	if r.activity ~= "" then
		table.insert(body, ui.el("div", { class = "ah-doing", text = r.activity }))
	end
	if r.tasks_total > 0 then
		table.insert(body, ui.el("div", { class = "ah-prog" }, {
			track_view(r.tasks_done / r.tasks_total),
			ui.el("div", { class = "ah-meta", text = string.format("%d/%d · %s", r.tasks_done, r.tasks_total, r.task_now) }),
		}))
	end
	-- 미리보기 카드: 에이전트와 모델 아래에 답변을 Markdown 그대로 그림
	local about = if r.model ~= "" then r.agent .. " · " .. r.model else r.agent
	return ui.el("div", {
		class = "ah-row", attrs = { role = "button" }, actions = { click = "go=" .. id },
		hovercard = ui.node("md", { text = if d.full ~= "" then "**" .. about .. "**\n\n" .. d.full else about }),
	}, {
		ui.el("span", { class = "ah-grip" }, { ui.el("i"), ui.el("i"), ui.el("i"), ui.el("i"), ui.el("i"), ui.el("i") }),
		ui.node("avatar", { variant = "square", size = "sm", text = r.agent, icon = icon_of(r.agent) }),
		ui.el("div", { class = "ah-body" }, body),
		ui.el("div", { class = "ah-side" }, {
			ui.el("div", { class = "ah-time", text = r.time }),
			ui.el("div", { class = "ah-where", text = if d.folder ~= "" and r.place ~= "" then d.folder .. " · " .. r.place else d.folder .. r.place }),
		}),
	})
end

local function build(rows: { Row }, details: { [string]: Detail }): Node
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
				ui.el("span", { class = "ah-mark ah-" .. s }),
				ui.el("b", { text = tostring(#g) }),
				ui.el("span", { text = t("ui.state." .. s) }),
			}))
			local list = { ui.el("div", { class = "ah-head" }, {
				ui.el("span", { class = "ah-key" }, {
					ui.el("span", { class = "ah-mark ah-" .. s }), ui.el("span", { text = t("ui.state." .. s) }),
				}),
				ui.el("span", { text = tostring(#g) }),
			}) }
			local items = {}
			for _, r in g do
				local parts = { row_view(r, details[string.format("%.0f", r.pane)]) }
				local subs = subs_view(r)
				if subs then table.insert(parts, subs) end
				table.insert(items, ui.el("div", { key = string.format("p%.0f", r.pane), class = (if r.focused then "ah-item focused is-" else "ah-item is-") .. r.state }, parts))
			end
			table.insert(list, ui.el("div", { key = "z", class = "ah-zone", drag = "order" }, items))
			table.insert(body, ui.el("section", { key = s, class = "ah-group g-" .. s }, list))
		end
	end
	if #rows == 0 then
		table.insert(body, ui.el("div", { class = "ah-empty", text = t("ui.none") }))
	end
	return ui.el("div", { class = "ah ah-pane" }, {
		ui.el("div", { class = "ah-top" }, {
			ui.el("span", { text = t("ui.agents") }), ui.el("span", { class = "ah-total", text = tostring(#rows) }),
		}),
		ui.el("div", { class = "ah-bar" }, bar),
		ui.el("div", { class = "ah-legend" }, legend),
		ui.el("div", { class = "ah-list" }, body),
		ui.el("div", { class = "ah-foot" }, {
			ui.el("span", { text = t("ui.hint") }),
			ui.el("span", { class = "ah-new", text = t("ui.new"), attrs = { role = "button" }, actions = { click = "new" } }),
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

-- 이미 열려 있으면 그 pane으로 이동함
local function open_pane(cx: WindowCx)
	local open = hubs(cx)[1]
	if open then
		local info = cx.session:pane(open)
		if info and info.parked then cx.layout:unpark(open) else cx.layout:focus(open) end
		return
	end
	local details = {}
	local _, err = cx.canvas:open({ title = "Agent Hub", view = build(collect(cx, details), details), dir = "right", ratio = 0.5 })
	if err then cx:toast("error", t("cmd.failed"), err) end
end

local function side(): string
	return if tern.kv.get("side") == "left" then "left" else "right"
end

local function side_model(cx: WindowCx, rows: { Row }): any
	for _, r in rows do
		(r :: any).icon = string.gsub(icon_of(r.agent) or "sparkle", ":", "-")
	end
	-- pane으로 열어 둔 Agent Hub도 목록 위에 보여줌
	local opened, place = {}, tab_places(cx)
	for _, pane in hubs(cx) do
		local p = cx.session:pane(pane)
		if p then table.insert(opened, { pane = pane, focused = p.focused == true, place = place_of(p, place) }) end
	end
	return { rows = tern.json.array(rows), hubs = tern.json.array(opened), side = side() }
end

-- 상단 도구 버튼 옆에 두는 여닫기 버튼
local function sync_button()
	pcall(tern.ui.update, "toggle", { button = true, on = docked })
end

local function undock()
	docked = false
	sync_button()
	if not mounted then return end
	-- 패널과 터미널을 함께 움직이고, 끝난 뒤에 패널을 없앰. 그 사이 다시 열면 그대로 둠
	tern.css("dock", string.format(".tn-stage { margin-%s: 0px !important; %s }", side(), SLIDE))
	last_model.closing = true
	tern.ui.update(MOUNT, last_model)
	tern.timer(CLOSE_MS, function()
		if docked or not mounted then return end
		mounted = false
		tern.ui.unmount(MOUNT)
		tern.css("dock", "")
	end)
end

local function refresh_side(cx: WindowCx, rows: { Row })
	if not docked then return end
	local model = side_model(cx, rows)
	local key = tern.json.encode(model)
	if key == docked_last then return end
	docked_last = key
	last_model = model
	tern.ui.update(MOUNT, model)
end

local refresh: () -> ()

local function fold(pane: number?)
	if not pane then return end
	folds[pane] = not folds[pane]
	refresh()
end

-- 세션의 실제 이름도 바꾸려고 보낼 차례를 기다리는 이름. claude와 omp만 /rename을 명령으로 받음
local RENAMES = { claude = true, omp = true }
local function pending(): { [string]: Alias }
	local saved: any = tern.kv.get("pending")
	return if type(saved) == "table" then saved else {}
end

-- (쓰던 글이 없는지, Tern이 그리는 입력칸인지). 확인하지 못하면 보내지 않음
local function composer_empty(cx: WindowCx, pane: number): (boolean, boolean)
	local empty, chat = false, false
	local function walk(n: any)
		if type(n) ~= "table" then return end
		if n.k == "editor" and n.p then chat, empty = true, n.p.text == "" and n.p.sendable ~= false end
		for _, c in n.c or {} do walk(c) end
	end
	walk(dock_of(cx, pane))
	if chat then return empty, true end
	-- 셸에서 실행한 Claude Code: 아래쪽 두 가로줄 사이의 입력 줄을 봄
	local ok, read = pcall(function() return (cx.session :: any):read(pane, { lines = 20 }) end)
	local lines = if ok and type(read) == "table" then read.lines else nil
	if type(lines) ~= "table" then return false, false end
	for i = #lines - 1, 2, -1 do
		if string.find(lines[i - 1], "^──") and string.find(lines[i + 1], "^──") then
			local text = string.match(lines[i], "^>(.*)$") or string.match(lines[i], "^❯(.*)$")
			if not text then return false, false end
			text = string.gsub(string.gsub(text, "\194\160", " "), "^%s+", "")
			return text == "" or string.find(text, "^Try \"") ~= nil, false
		end
	end
	return false, false
end

local function send_renames(cx: WindowCx, queue: { [string]: Alias }, rows: { Row })
	local open = {}
	for _, p in cx.session:panes() do
		open[string.format("%.0f", p.pane)] = true
	end
	local changed = false
	for id in queue do
		if not open[id] then queue[id], changed = nil, true end
	end
	for _, r in rows do
		local id = string.format("%.0f", r.pane)
		local want = queue[id]
		if want and want.agent ~= r.agent then
			queue[id], changed = nil, true
		elseif want and (r.state == "idle" or r.state == "done") then
			local empty, chat = composer_empty(cx, r.pane)
			if empty then
				queue[id], changed = nil, true
				-- omp에 try_ask로 보내면 답변이 없어 계속 작업 중으로 남으므로 키 입력으로 보냄
				local ok, err = pcall(function()
					if chat and r.agent ~= "omp" then cx.agents:try_ask(r.pane, "/rename " .. want.name) else cx:run(r.pane, "/rename " .. want.name .. "\r") end
				end)
				if not ok then tern.log.error("agent-hub rename", err) end
			end
		end
	end
	if changed then tern.kv.set("pending", queue) end
end

-- 값은 "<pane>,<이름>". 이름이 비었거나 원래 이름과 같으면 붙인 이름을 지움
local function rename(value: string, cx: WindowCx)
	local id, name = string.match(value, "^(%d+),(.*)$")
	if not id then return end
	local names, open = aliases(), {}
	for _, p in cx.session:panes() do open[string.format("%.0f", p.pane)] = true end
	for pane in names do
		if not open[pane] then names[pane] = nil end
	end
	name = clip(string.match(string.gsub(name, "%c", " "), "^%s*(.-)%s*$"), 80)
	local queue = pending()
	for _, r in collect(cx) do
		if string.format("%.0f", r.pane) == id then
			names[id] = if name == "" or name == r.original then nil else { name = name, agent = r.agent }
			queue[id] = if names[id] and RENAMES[r.agent] then names[id] else nil
		end
	end
	tern.kv.set("names", names)
	tern.kv.set("pending", queue)
	refresh()
end

local go: (number?, WindowCx) -> boolean

local function dock(cx: WindowCx)
	-- 작업 영역에 여백을 줘서 패널이 터미널을 가리지 않게 함
	local css = string.format(".tn-stage { margin-%s: %dpx !important; %s }", side(), WIDTH, SLIDE)
	-- Tern 알림은 창 오른쪽 위에 고정돼 있어 패널 폭만큼 옆으로 옮김
	if side() == "right" then css ..= string.format(" #banners.tn-bn-stack, .tn-nd.stage { right: %dpx !important; }", WIDTH + 12) end
	tern.css("dock", css)
	local model = side_model(cx, collect(cx))
	docked_last = tern.json.encode(model)
	docked = true
	sync_button()
	last_model = model
	if mounted then
		tern.ui.update(MOUNT, model)
		return
	end
	mounted = true
	tern.ui.mount(MOUNT, {
		ui = "main",
		slot = "overlay.panel",
		model = model,
		event = function(ev, ecx)
			if ev.ev == "go" then
				go(tonumber(ev.value), ecx)
			elseif ev.ev == "order" then
				reorder(ev.value, ecx)
				refresh()
			elseif ev.ev == "rename" then
				rename(ev.value, ecx)
			elseif ev.ev == "fold" then
				fold(tonumber(ev.value))
			elseif ev.ev == "new" then
				ecx:command("new_agent_block")
			elseif ev.ev == "pane" then
				open_pane(ecx)
				refresh()
			elseif ev.ev == "close" then
				tern.kv.set("docked", false)
				undock()
			end
		end,
		closed = function(reason, err)
			docked, mounted = false, false
			sync_button()
			tern.css("dock", "")
			if reason == "failed" then tern.log.error("agent-hub", err) end
		end,
	})
end

-- 목록은 한 번만 모아 이름 변경, 사이드 패널, pane이 함께 씀
local function update(cx: WindowCx)
	local panes, queue = hubs(cx), pending()
	if #panes == 0 then last = "" end
	local renaming = next(queue) ~= nil
	if not docked and #panes == 0 and not renaming then return end
	local details = {}
	local rows = collect(cx, details)
	if renaming then send_renames(cx, queue, rows) end
	refresh_side(cx, rows)
	if #panes == 0 then return end
	local key = tern.json.encode({ rows = tern.json.array(rows), details = details, panes = tern.json.array(panes) })
	if key == last then return end
	last = key
	local view = build(rows, details)
	for _, pane in panes do cx.canvas:set(pane, { view = view }) end
end

-- 한꺼번에 몰려오는 이벤트는 한 번의 갱신으로 합침
local queued = false
refresh = function()
	if queued then return end
	queued = true
	tern.timer(30, function(cx)
		queued = false
		if cx then update(cx) end
	end)
end

local function toggle(cx: WindowCx)
	tern.kv.set("docked", not docked)
	if docked then undock() else dock(cx) end
end

tern.command({
	id = "side",
	title = t("cmd.side"),
	description = t("cmd.side_desc"),
	icon = "sparkle",
	keys = { "ctrl+alt+a" },
	run = toggle,
})

tern.command({
	id = "side-swap",
	title = t("cmd.swap"),
	icon = "sparkle",
	run = function(cx)
		tern.kv.set("side", if side() == "left" then "right" else "left")
		if docked then dock(cx) end
	end,
})

tern.command({
	id = "open",
	title = t("cmd.pane"),
	description = t("cmd.pane_desc"),
	icon = "sparkle",
	run = open_pane,
})

go = function(pane, cx)
	local info = if pane then cx.session:pane(pane) else nil
	if not pane or not info then return false end
	if info.parked then cx.layout:unpark(pane) else cx.layout:focus(pane) end
	return true
end

-- pane(canvas)에는 입력칸을 넣을 수 없어 Tern의 입력창으로 이름을 받음
local function ask_name(id: string, cx: WindowCx)
	for _, r in collect(cx) do
		if string.format("%.0f", r.pane) == id then
			cx:prompt({ value = r.title, placeholder = r.original, icon = "sparkle", action = t("ui.rename") }):next(function(name, err, later)
				if err then tern.log.error("agent-hub rename", err) end
				if name then rename(id .. "," .. name, later) end
			end)
			return
		end
	end
end

tern.on("canvas_action", function(ev, cx)
	if ev.act == "new" then
		cx:command("new_agent_block")
		return true
	end
	-- act는 "=" 앞부분, value는 뒷부분임
	if ev.act == "fold" then
		fold(tonumber(ev.value))
		return true
	elseif ev.act == "order" then
		local moved = string.match(ev.item or "", "p(%d+)$")
		local rows, state = collect(cx), nil
		for _, r in rows do
			if string.format("%.0f", r.pane) == moved then state = r.state end
		end
		-- 같은 상태의 나머지 카드 중 놓은 자리에 있는 것 바로 앞으로 옮김
		local rest: { string } = {}
		for _, r in rows do
			local id = string.format("%.0f", r.pane)
			if r.state == state and id ~= moved then table.insert(rest, id) end
		end
		if moved then reorder(moved .. "," .. (rest[(tonumber(ev.value) or 0) + 1] or ""), cx) end
		refresh()
		return true
	elseif ev.act == "rename" then
		ask_name(tostring(ev.value), cx)
		return true
	elseif ev.act == "go" then
		return go(tonumber(ev.value), cx)
	end
	return false
end)

for _, name in { "agent_state", "agent_finished", "pane_closed", "focus", "title" } do
	(tern.on :: any)(name, function() refresh() end)
end

-- 이벤트가 없는 일반 셸 CLI와 경과 시간은 주기적으로 갱신함
local function tick(cx: WindowCx?)
	tern.timer(2000, tick)
	if cx then update(cx) end
end
tick(nil)

tern.timer(150, function()
	tern.ui.mount("toggle", {
		ui = "main",
		slot = "overlay.panel",
		model = { button = true, on = docked },
		event = function(ev, ecx)
			if ev.ev == "toggle" then toggle(ecx) end
		end,
	})
end)

-- 지난번에 열어둔 상태면 다시 엶
tern.timer(200, function(cx)
	if cx and not docked and tern.kv.get("docked") == true then dock(cx) end
end)
