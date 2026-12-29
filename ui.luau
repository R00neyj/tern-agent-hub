--!strict
-- 사이드 패널 화면

local kit = tern.kit
local view = kit.view()
local ORDER = { "waiting_input", "working", "done", "idle", "exited" }
local t = tern.i18n.t

local function send(name: string, value: string?)
	return function(ui: any, ev: any) ui.send(ev.key, name, value or "") end
end

-- 값은 "<상태>:<pane>\t<자리>\t<바로 뒤에 올 카드의 key>"로 옴
local function dropped(ui: any, ev: any)
	local pane, before = string.match(ev.value, "^[%w_]+:(%d+)\t%d+\t(.*)$")
	if pane then ui.send(ev.key, "order", pane .. "," .. (string.match(before, "p(%d+)$") or "")) end
end

local bound: { [string]: string } = {}

-- 이름을 고치는 중인 pane과 입력한 내용
local editing: string? = nil
local draft = ""
local focused: string? = nil
local last_model: any = nil
local draw: (ui: any, model: any) -> ()

local function finish(ui: any, key: string, save: boolean)
	local id = editing
	if not id then return end
	editing = nil
	if save then ui.send(key, "rename", id .. "," .. draft) end
	draw(ui, last_model)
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
	last_model = model
	local drags: { [string]: string } = {}
	local field: string? = nil
	view.render(ui, "", nil, function(root: any)
		local el = kit.el
		local groups: { [string]: { any } } = {}
		for _, r in model.rows do
			groups[r.state] = groups[r.state] or {}
			table.insert(groups[r.state], r)
		end
		local box = el(root, "box", "div", { class = "ah ah-side-panel " .. model.side .. (if model.closing then " closing" else "") })
		local top = el(box, "top", "div", { class = "ah-top" })
		el(top, "t", "span", { text = t("ui.agents") .. " " .. #model.rows })
		el(top, "x", "button", { class = "ah-x", text = "×", title = t("ui.close_panel"), on = { click = send("close") } })
		local bar = el(box, "bar", "div", { class = "ah-bar" })
		local legend = el(box, "legend", "div", { class = "ah-legend" })
		local list = el(box, "list", "div", { class = "ah-list" })
		if #model.rows == 0 then
			el(list, "empty", "div", { class = "ah-empty", text = t("ui.none") })
		end
		for _, s in ORDER do
			local g = groups[s]
			if g then
				for i in g do el(bar, s .. i, "span", { class = "ah-seg ah-" .. s }) end
				local k = el(legend, s, "span", { class = "ah-key ah-" .. s })
				el(k, "d", "span", { class = "ah-mark ah-" .. s })
				el(k, "l", "span", { text = #g .. " " .. t("ui.state." .. s) })
				local sec = el(list, s, "section", { class = "ah-group g-" .. s })
				local head = el(sec, "h", "div", { class = "ah-head" })
				local name = el(head, "l", "span", { class = "ah-key" })
				el(name, "d", "span", { class = "ah-mark ah-" .. s })
				el(name, "t", "span", { text = t("ui.state." .. s) })
				el(head, "n", "span", { text = tostring(#g) })
				local zone = el(sec, "z", "div", { class = "ah-zone", ["data-drop-accept"] = s .. ":", on = { drop = dropped } })
				for _, r in g do
					local id = string.format("%.0f", r.pane)
					local item = el(zone, "p" .. id, "div", { class = if r.focused then "ah-item focused" else "ah-item" })
					drags[item.key] = s .. ":" .. id
					local row = el(item, "row", "div", { class = "ah-row", role = "button", on = if editing == id then {} else { click = function(kui: any, ev: any)
						-- 연필 버튼을 누른 클릭은 이동으로 처리하지 않음
						if not string.find(ev.target, "/edit$") and editing ~= id then kui.send(ev.key, "go", id) end
					end } })
					local grip = el(row, "g", "span", { class = "ah-grip", title = t("ui.drag") })
					for i = 1, 6 do el(grip, i, "i", {}) end
					el(row, "i", "span", { class = "ah-icon", icon = r.icon })
					local body = el(row, "b", "div", { class = "ah-body" })
					if editing == id then
						field = el(body, "name", "input", {
							class = "ah-name", value = draft, ["aria-label"] = t("ui.rename"), placeholder = r.original,
							on = {
								input = function(_ui: any, ev: any) draft = ev.value end,
								keydown = function(kui: any, ev: any)
									if ev.value == "Enter" then finish(kui, ev.key, true) end
								end,
								-- 아무것도 안 쓰고 다른 곳을 누르면 그대로 둠
								blur = function(kui: any, ev: any) finish(kui, ev.key, draft ~= "") end,
							},
						}).key
					else
						local line = el(body, "t", "div", { class = "ah-line" })
						el(line, "t", "div", { class = "ah-title", text = r.title, title = r.original })
						el(line, "edit", "button", {
							class = "ah-edit", text = "✎", title = t("ui.rename"),
							on = { click = function(kui: any, _ev: any)
								editing, draft = id, ""
								draw(kui, last_model)
							end },
						})
					end
					el(body, "s", "div", { class = "ah-sub", text = if r.message ~= "" then r.message else t("ui.state." .. s) })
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
					local when = el(right, "t", "div", { class = "ah-when", title = t("ui.state." .. s) })
					el(when, "d", "span", { class = "ah-mark ah-" .. s })
					el(when, "t", "span", { text = r.time })
					el(right, "p", "div", { text = r.place })
					if #r.subs > 0 then
						local subs = el(item, "s", "div", { class = "ah-subs" })
						local btn = el(subs, "f", "button", {
							class = if r.open then "ah-fold open" else "ah-fold",
							title = if r.open then t("ui.fold") else t("ui.unfold"), on = { click = send("fold", id) },
						})
						el(btn, "c", "span", { class = "ah-chev", text = "›" })
						el(btn, "l", "span", { text = r.subs_label })
						-- 접혀 있어도 그려 두고 높이만 바꿔야 전환이 보임
						local wrap = el(subs, "w", "div", { class = if r.open then "ah-sub-wrap open" else "ah-sub-wrap" })
						local items = el(el(wrap, "c", "div", { class = "ah-sub-clip" }), "l", "div", { class = "ah-sub-list" })
						for i, sub in r.subs do
							local line = el(items, "l" .. i, "div", { class = "ah-sub-run " .. sub.status, title = if sub.note ~= "" then sub.note else sub.name })
							el(line, "d", "span", { class = "ah-dot" })
							el(line, "t", "span", { class = "ah-title", text = sub.name })
						end
					end
				end
			end
		end
		local foot = el(box, "foot", "div", { class = "ah-foot" })
		el(foot, "h", "span", { text = t("ui.hint") })
		el(foot, "n", "span", { class = "ah-new", role = "button", text = t("ui.new"), on = { click = send("new") } })
	end)
	-- 새로 생긴 카드에만 끌기를 붙임
	for key, payload in drags do
		if bound[key] ~= payload then ui.drag(key, payload, { axis = "y" }) end
	end
	bound = drags
	if field and field ~= focused then
		ui.shortcut(field, "escape", "cancel")
		ui.focus(field)
	end
	focused = field
end

return { mount = draw, update = draw, event = function(ui: any, ev: any)
	if ev.ev == "shortcut" then
		if ev.value == "cancel" then finish(ui, ev.key, false) end
		return
	end
	view.event(ui, ev)
end }
