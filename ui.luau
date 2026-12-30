--!strict
-- 사이드 패널 화면

local kit = tern.kit
local view = kit.view()
local ORDER = { "waiting_input", "working", "done", "idle", "exited" }
local t = tern.i18n.t

local function send(name: string, value: string?)
	return function(ui: any, ev: any) ui.send(ev.key, name, value or "") end
end

-- 마우스가 패널 위에 있는 동안 고정해 두는 카드 배치. 누르려는 카드가 다른 자리로 옮겨 가지 않게 함
local held: { any }? = nil
local shown: { any } = {}
local moved, still = false, 0
local watch: number? = nil
-- 순서를 직접 바꾼 뒤 오는 첫 모델은 고정하지 않고 받아들임
local accept = false
local HOLD_STILL = 5

-- 값은 "<상태>:<pane>\t<자리>\t<바로 뒤에 올 카드의 key>"로 옴
local function dropped(ui: any, ev: any)
	local pane, before = string.match(ev.value, "^[%w_]+:(%d+)\t%d+\t(.*)$")
	accept = pane ~= nil
	if pane then ui.send(ev.key, "order", pane .. "," .. (string.match(before, "p(%d+)$") or "")) end
end

local bound: { [string]: string } = {}
local glided: { [string]: boolean } = {}
local GLIDE = { flip = 380, bounce = 0.08, exit = 160 }
-- 카드마다 마지막으로 그린 모습. 높이가 바뀌는 순간을 알아내는 데 씀
type Drawn = { key: string, group: string, size: string, card: any }
local drawn: { [string]: Drawn } = {}
local settling: { [string]: boolean } = {}
-- 여닫는 중인 카드의 바뀌기 전 모습. FOLD_MS는 hub.css의 여닫힘 시간보다 조금 길어야 함
local folding: { [string]: any } = {}
local frozen = 0
local STILL = { flip = 0, exit = 0 }
local FOLD_MS = 280

-- 이름을 고치는 중인 pane과 입력한 내용
local editing: string? = nil
local draft = ""
local focused: string? = nil
-- 지금 포커스된 pane과, 고치기 시작했을 때 포커스돼 있던 pane
local at_pane: string? = nil
local edit_from: string? = nil
local last_model: any = nil
local draw: (ui: any, model: any) -> ()

local function finish(ui: any, key: string, save: boolean)
	local id = editing
	if not id then return end
	editing = nil
	if save then ui.send(key, "rename", id .. "," .. draft) end
	draw(ui, last_model)
end

local function release(ui: any)
	if watch then ui.cancel(watch) end
	watch = nil
	if not held then return end
	held = nil
	draw(ui, last_model)
end

local function hold(ui: any)
	moved = true
	if watch then return end
	held, still = shown, 0
	-- 마우스를 올려둔 채 자리를 비운 경우에는 다시 정렬함
	watch = ui.every(1000, function(later: any)
		still = if moved then 0 else still + 1
		moved = false
		if still >= HOLD_STILL and not editing then release(later) end
	end)
end

-- 고정 중이면 카드의 자리와 높이는 그대로 두고 상태, 제목, 메시지 같은 내용만 새로 바꿈
local function arrange(rows: { any }): { any }
	local out = {}
	if not held then
		for _, r in rows do
			local card = table.clone(r)
			card.group = r.state
			table.insert(out, card)
		end
		return out
	end
	local live: { [number]: any } = {}
	for _, r in rows do live[r.pane] = r end
	for _, old in held do
		local r = live[old.pane]
		local card = table.clone(r or old)
		card.group = old.group
		if not r then
			card.state, card.focused = "exited", false
		else
			if #r.subs ~= #old.subs then
				card.subs, card.subs_label, card.foldable = old.subs, old.subs_label, old.foldable
				if not old.foldable then card.open = true end
			end
			if (r.tasks_total > 0) ~= (old.tasks_total > 0) then
				card.tasks_done, card.tasks_total, card.task_now = old.tasks_done, old.tasks_total, old.task_now
			end
		end
		table.insert(out, card)
	end
	return out
end

-- 이동 효과는 크기 변화도 늘여서 잇기 때문에, 높이가 바뀌는 동안에는 모두 끄고 CSS 높이 전환을 따라가게 함
local function freeze(ui: any)
	frozen += 1
	local turn = frozen
	for key in glided do ui.motion(key, STILL) end
	ui.after(FOLD_MS, function(later: any)
		if turn ~= frozen then return end
		frozen = 0
		folding = {}
		draw(later, last_model)
		for key in glided do later.motion(key, GLIDE) end
	end)
end

-- 이름이 같은 서브에이전트가 여럿이어도 구분되게 차례를 붙임
local function keyed(subs: { any }): { any }
	local seen: { [string]: number } = {}
	local out = {}
	for _, sub in subs do
		local n = (seen[sub.name] or 0) + 1
		seen[sub.name] = n
		table.insert(out, { key = sub.name .. "#" .. n, sub = sub })
	end
	return out
end

local function index_of(lines: { any }, key: string): number?
	for i, line in lines do
		if line.key == key then return i end
	end
	return nil
end

-- 사라지는 줄은 원래 자리에 잠시 남겨 두고, 새 줄에는 표시를 붙임
local function with_changes(lines: { any }, before: { any }): { any }
	local out = {}
	for _, line in lines do
		table.insert(out, { key = line.key, sub = line.sub, phase = if #before > 0 and not index_of(before, line.key) then " entering" else "" })
	end
	for i, line in before do
		if not index_of(lines, line.key) then
			local at = if i > 1 then index_of(out, before[i - 1].key) or 0 else 0
			table.insert(out, at + 1, { key = line.key, sub = line.sub, phase = " leaving" })
		end
	end
	return out
end

local function signature(card: any): string
	local names = {}
	for _, line in keyed(card.subs) do table.insert(names, line.key) end
	return tostring(card.open) .. tostring(card.foldable) .. table.concat(names, "\t")
end

local function steady(ui: any, cards: { any })
	for _, card in cards do
		local id = string.format("%.0f", card.pane)
		local old = drawn[id]
		if old and (settling[id] or old.group ~= card.group) and (signature(card) ~= old.size or (card.tasks_total > 0) ~= (old.card.tasks_total > 0)) then
			-- 자리도 같이 옮기는 중이면 옛 높이로 먼저 이동하고, 도착한 뒤에 줄임
			local was = old.card
			card.subs, card.subs_label, card.foldable, card.open = was.subs, was.subs_label, was.foldable, was.open
			card.tasks_done, card.tasks_total, card.task_now = was.tasks_done, was.tasks_total, was.task_now
			if not settling[id] then
				settling[id] = true
				ui.after(GLIDE.flip + 40, function(later: any)
					settling[id] = nil
					draw(later, last_model)
				end)
			end
		end
		local size = signature(card)
		if old and old.size ~= size then
			folding[id] = old.card
			freeze(ui)
		elseif old and (card.tasks_total > 0) ~= (old.card.tasks_total > 0) then
			freeze(ui)
		end
		local was = folding[id]
		card.lines = keyed(card.subs)
		card.closing = false
		if was and #card.subs == 0 and #was.subs > 0 then
			card.lines, card.closing = keyed(was.subs), true
			card.subs_label, card.foldable = was.subs_label, was.foldable
		elseif was then
			card.lines = with_changes(card.lines, keyed(was.subs))
		end
		drawn[id] = { key = if old then old.key else "", group = card.group, size = size, card = card }
	end
end

-- 미리보기: 카드마다 "in"(보임) 또는 "out"(사라지는 중). 시간은 hub.css의 ah-tip-out과 같아야 함
type Tip = { phase: string, group: string }
local tips: { [string]: Tip } = {}
local hovering: string? = nil
local TIP_DELAY, TIP_NEXT, TIP_OUT = 350, 70, 170

local function hide_tip(ui: any, id: string)
	if hovering == id then hovering = nil end
	local tip = tips[id]
	if not tip or tip.phase == "out" then return end
	local gone: Tip = { phase = "out", group = tip.group }
	tips[id] = gone
	draw(ui, last_model)
	ui.after(TIP_OUT, function(later: any)
		if tips[id] ~= gone then return end
		tips[id] = nil
		draw(later, last_model)
	end)
end

local function show_tip(ui: any, id: string, group: string)
	hovering = id
	-- 다른 카드의 미리보기를 보던 중이면 바로 이어서 띄움
	ui.after(if next(tips) then TIP_NEXT else TIP_DELAY, function(later: any)
		if hovering ~= id or editing == id or (tips[id] and tips[id].phase == "in") then return end
		tips[id] = { phase = "in", group = group }
		draw(later, last_model)
	end)
end

draw = function(ui: any, model: any)
	if model.button then
		view.render(ui, "", nil, function(root: any)
			kit.el(root, "toggle", "button", {
				class = if model.on then "ah-toggle on" else "ah-toggle", icon = "sparkle",
				title = if model.on then t("ui.close") else t("ui.open"), on = { click = send("toggle") },
			})
		end)
		return
	end
	-- 다른 pane으로 옮겨 가면 이름 고치기를 끝냄
	local now: string? = nil
	for _, r in model.rows do
		if r.focused then now = string.format("%.0f", r.pane) end
	end
	if editing and now and now ~= edit_from then
		local id = editing
		editing = nil
		if draft ~= "" then ui.send(next(bound) or id, "rename", id .. "," .. draft) end
	end
	if model.closing or (accept and model ~= last_model) then held, accept = nil, false end
	last_model, at_pane = model, now or at_pane
	shown = arrange(model.rows)
	steady(ui, shown)
	if watch and not model.closing then held = shown end
	-- 카드가 없어지거나 다른 상태로 옮겨 가면 떠남 이벤트가 오지 않으므로 여기서 지움
	local group_of: { [string]: string } = {}
	for _, r in shown do group_of[string.format("%.0f", r.pane)] = r.group end
	for id, tip in tips do
		if model.closing or group_of[id] ~= tip.group then tips[id] = nil end
	end
	local drags: { [string]: string } = {}
	local gliding: { string } = {}
	local field: string? = nil
	view.render(ui, "", nil, function(root: any)
		local el = kit.el
		local groups: { [string]: { any } } = {}
		for _, r in shown do
			groups[r.group] = groups[r.group] or {}
			table.insert(groups[r.group], r)
		end
		local box = el(root, "box", "div", { class = "ah ah-side-panel " .. model.side .. (if model.closing then " closing" else ""), on = { pointermove = function(kui: any, _ev: any) hold(kui) end, pointerleave = function(kui: any, _ev: any) release(kui) end, pointerdown = function(kui: any, ev: any)
			-- 고치는 중인 카드 밖을 누르면 끝냄
			if editing and not string.find(ev.target .. "/", "/p" .. editing .. "/", 1, true) then finish(kui, ev.key, draft ~= "") end
		end } })
		local top = el(box, "top", "div", { class = "ah-top" })
		el(top, "t", "span", { text = t("ui.agents") .. " " .. #shown })
		el(top, "x", "button", { class = "ah-x", text = "×", title = t("ui.close_panel"), on = { click = send("close") } })
		local bar = el(box, "bar", "div", { class = "ah-bar" })
		local legend = el(box, "legend", "div", { class = "ah-legend" })
		local list = el(box, "list", "div", { class = "ah-list" })
		for _, h in model.hubs do
			local id = string.format("%.0f", h.pane)
			local hub = el(list, "hub" .. id, "div", {
				class = if h.focused then "ah-hub focused" else "ah-hub", role = "button", on = { click = send("go", id) },
			})
			el(hub, "i", "span", { class = "ah-icon", icon = "sparkle" })
			el(hub, "t", "span", { class = "ah-title", text = "Agent Hub" })
			el(hub, "p", "span", { class = "ah-place", text = h.place })
		end
		-- 카드가 그룹을 옮겨도 같은 노드로 남아야 미끄러지듯 이동하므로 한 목록에 둠
		local zone = el(list, "z", "div", { class = "ah-zone", on = { drop = dropped } })
		if #shown == 0 then
			el(list, "empty", "div", { class = "ah-empty", text = t("ui.none") })
		end
		for _, s in ORDER do
			local g = groups[s]
			if g then
				for i in g do el(bar, s .. i, "span", { class = "ah-seg ah-" .. s }) end
				local k = el(legend, s, "span", { class = "ah-key ah-" .. s })
				el(k, "d", "span", { class = "ah-mark ah-" .. s })
				el(k, "l", "span", { text = #g .. " " .. t("ui.state." .. s) })
				local head = el(zone, "h-" .. s, "div", { class = "ah-part ah-head g-" .. s })
				table.insert(gliding, head.key)
				local name = el(head, "l", "span", { class = "ah-key" })
				el(name, "d", "span", { class = "ah-mark ah-" .. s })
				el(name, "t", "span", { text = t("ui.state." .. s) })
				el(head, "n", "span", { text = tostring(#g) })
				for _, r in g do
					local id = string.format("%.0f", r.pane)
					local item = el(zone, "p" .. id, "div", { class = "ah-part ah-item g-" .. s .. (if r.focused then " focused" else "") })
					table.insert(gliding, item.key)
					drawn[id].key = item.key
					drags[item.key] = s .. ":" .. id
					local row = el(item, "row", "div", { class = "ah-row", role = "button", on = {
						pointerenter = function(kui: any, _ev: any) show_tip(kui, id, s) end,
						pointerleave = function(kui: any, _ev: any) hide_tip(kui, id) end,
						click = function(kui: any, ev: any)
						hide_tip(kui, id)
						-- 편집을 시작한 클릭도 여기로 전달되므로, 고치는 중에는 아무것도 하지 않음
						if editing == id then return end
						-- 연필 버튼을 누른 클릭은 이동으로 처리하지 않음
						if not string.find(ev.target, "/edit$") and not string.find(ev.target, "/cancel$") then kui.send(ev.key, "go", id) end
					end } })
					local grip = el(row, "g", "span", { class = "ah-grip", title = t("ui.drag") })
					for i = 1, 6 do el(grip, i, "i", {}) end
					el(row, "i", "span", { class = "ah-icon", icon = r.icon })
					local body = el(row, "b", "div", { class = "ah-body" })
					if editing == id then
						local line = el(body, "t", "div", { class = "ah-line" })
						field = el(line, "name", "input", {
							class = "ah-name", value = draft, ["aria-label"] = t("ui.rename"), placeholder = r.original,
							on = {
								input = function(_ui: any, ev: any) draft = ev.value end,
								-- 아무것도 안 쓰고 다른 곳을 누르면 그대로 둠
								blur = function(kui: any, ev: any) finish(kui, ev.key, draft ~= "") end,
							},
						}).key
						-- click은 blur 뒤에 와서 이미 저장되므로 pointerdown에서 취소함
						el(line, "cancel", "button", { class = "ah-edit ah-cancel", text = "×", title = t("ui.cancel"), on = {
							pointerdown = function(kui: any, ev: any) finish(kui, ev.key, false) end,
							click = function(kui: any, ev: any) finish(kui, ev.key, false) end,
						} })
					else
						local line = el(body, "t", "div", { class = "ah-line" })
						el(line, "t", "div", { class = "ah-title", text = r.title, title = if r.message == "" then r.original else nil })
						el(line, "edit", "button", {
							class = "ah-edit", text = "✎", title = t("ui.rename"),
							on = { click = function(kui: any, _ev: any)
								editing, draft, edit_from = id, "", at_pane
								draw(kui, last_model)
							end },
						})
					end
					-- 지금 쓰는 도구가 있으면 메시지 대신 보여줌. 메시지는 미리보기로 볼 수 있음
					local doing = r.state == "working" and r.activity ~= ""
					el(body, "s", "div", {
						class = if doing then "ah-sub ah-doing" else "ah-sub",
						text = if doing then r.activity elseif r.message ~= "" then r.message else t("ui.state." .. r.state),
					})
					el(body, "m", "div", { class = "ah-meta", text = if r.model ~= "" then r.agent .. " · " .. r.model else r.agent })
					if r.tasks_total > 0 then
						local prog = el(body, "p", "div", { class = "ah-prog", title = r.task_now })
						local track = el(prog, "b", "div", { class = "ah-track" })
						for i = 1, 20 do
							el(track, i, "i", { class = if i <= math.floor(r.tasks_done / r.tasks_total * 20 + 0.5) then "on" else "" })
						end
						el(prog, "t", "div", { class = "ah-meta", text = r.tasks_done .. "/" .. r.tasks_total .. " · " .. r.task_now })
					end
					local right = el(row, "r", "div", { class = "ah-side" })
					local when = el(right, "t", "div", { class = "ah-when", title = if r.message == "" then t("ui.state." .. r.state) else nil })
					el(when, "d", "span", { class = "ah-mark ah-" .. r.state })
					el(when, "t", "span", { text = r.time })
					el(right, "p", "div", { text = r.place })
					local tip = tips[id]
					if r.message ~= "" and editing ~= id and tip then
						-- text 안의 줄바꿈은 그려지지 않으므로 둘째 줄부터 따로 넣음
						local lines = string.split(r.preview, "\n")
						local box = kit.tooltip(item, "tip", row, lines[1], {
							side = if model.side == "left" then "right" else "left", gap = 10, open = true,
							class = "ah-tip " .. model.side .. " " .. tip.phase .. (if r.tasks_total > 0 then " tall" else ""),
						})
						for i = 2, #lines do el(box, "l" .. i, "div", { class = "tt-lbl", text = lines[i] }) end
					end
					if #r.lines > 0 then
						local subs = el(item, "s", "div", { class = if r.closing then "ah-subs closing" else "ah-subs" })
						if r.foldable then
							local btn = el(subs, "f", "button", {
								class = if r.open then "ah-fold open" else "ah-fold",
								title = if r.open then t("ui.fold") else t("ui.unfold"), on = { click = send("fold", id) },
							})
							el(btn, "c", "span", { class = "ah-chev", text = "›" })
							el(btn, "l", "span", { text = r.subs_label })
						end
						-- 접혀 있어도 그려 두고 높이만 바꿔야 전환이 보임
						local wrap = el(subs, "w", "div", { class = if r.open and not r.closing then "ah-sub-wrap open" else "ah-sub-wrap" })
						local items = el(el(wrap, "c", "div", { class = "ah-sub-clip" }), "l", "div", { class = "ah-sub-list" })
						for _, entry in r.lines do
							local sub = entry.sub
							local line = el(items, "l" .. entry.key, "div", { class = "ah-sub-run " .. sub.status .. (entry.phase or ""), title = if sub.note ~= "" then sub.note else sub.name })
							el(line, "d", "span", { class = "ah-dot" })
							el(line, "t", "span", { class = "ah-title", text = sub.name })
						end
					end
				end
			end
		end
		local foot = el(box, "foot", "div", { class = "ah-foot" })
		el(foot, "h", "span", { text = t("ui.hint") })
		el(foot, "p", "span", { class = "ah-new", role = "button", text = t("ui.pane"), title = t("cmd.pane_desc"), on = { click = send("pane") } })
		el(foot, "n", "span", { class = "ah-new", role = "button", text = t("ui.new"), on = { click = send("new") } })
	end)
	local glides: { [string]: boolean } = {}
	for _, key in gliding do
		if not glided[key] then ui.motion(key, if frozen > 0 then STILL else GLIDE) end
		glides[key] = true
	end
	glided = glides
	for id, card in drawn do
		if not glides[card.key] then drawn[id] = nil end
	end
	-- 새로 생긴 카드에만 끌기를 붙임
	for key, payload in drags do
		if bound[key] ~= payload then ui.drag(key, payload, { axis = "y" }) end
	end
	bound = drags
	if field and field ~= focused then
		-- keydown으로 받으면 포커스가 돌아간 채팅창에도 Enter가 전달되므로 단축키로 가로챔
		ui.shortcut(field, "enter", "save")
		ui.shortcut(field, "escape", "cancel")
		-- ui.focus는 채팅창에 포커스가 있으면 무시되므로, 레이어로 열어 포커스를 가져옴. 닫히면 원래 자리로 돌아감
		ui.layer(field, "popover", { trap = "none", focus = field })
	end
	focused = field
end

return { mount = draw, update = draw, event = function(ui: any, ev: any)
	if ev.ev == "shortcut" then
		if ev.value == "save" or ev.value == "cancel" then finish(ui, ev.key, ev.value == "save") end
		return
	end
	view.event(ui, ev)
end }
