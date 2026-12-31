local wezterm = require("wezterm")

-- Resize mode redraws by reloading this file on every step, so it skips the
-- slow parts: the builder's validation and loading every built-in scheme.
local config = wezterm.GLOBAL.resize and {} or wezterm.config_builder()

-- Two environments this config runs in:
--   * windows: WezTerm.exe on Windows, opening the Ubuntu WSL distro as its
--     shell. Windows 11 rounds the window corners for free.
--   * gnome: the home Ubuntu desktop, where mutter draws a rounded titlebar.
local is_windows = wezterm.target_triple:find("windows") ~= nil

-- dofile, not require: require would look in ~/.config/wezterm first.
local THEMES_FILE = wezterm.config_dir .. (is_windows and "\\" or "/") .. "themes.lua"
wezterm.add_to_config_reload_watch_list(THEMES_FILE)
local themes = dofile(THEMES_FILE)
local theme_name = themes.current()
local theme = themes.build(theme_name)
config.colors = theme.colors
config.command_palette_bg_color = theme.menu_bg
config.command_palette_fg_color = theme.menu_fg
config.char_select_bg_color = theme.menu_bg
config.char_select_fg_color = theme.menu_fg
config.font = wezterm.font("Hack Nerd Font")
config.font_size = 13.0
config.window_background_opacity = 0.95
config.window_background_gradient = theme.gradient
config.hide_tab_bar_if_only_one_tab = true
if is_windows then
	-- Run as a Windows app but open the Ubuntu WSL distro as the shell, so the
	-- environment is the real Ubuntu while Windows 11 rounds the corners.
	--
	-- Launch wsl.exe directly instead of using the "WSL:" multiplexer domain:
	-- that domain runs a mux-server inside WSL over a socket that Windows keeps
	-- tearing down (os error 10054), which crashes the pane in a reconnect loop.
	-- A plain wsl.exe process is a stable, non-mux connection.
	config.default_prog = { "wsl.exe", "--distribution", "Ubuntu-24.04", "--cd", "~" }
	config.window_decorations = "TITLE|RESIZE"
else
	-- GNOME at home: XWayland + a titled frame lets mutter draw rounded corners.
	config.enable_wayland = false
	config.window_decorations = "TITLE|RESIZE"
end
config.use_fancy_tab_bar = true
config.window_padding = { left = 14, right = 14, top = 10, bottom = 10 }
config.window_frame = {
	font = wezterm.font("Hack Nerd Font", { weight = "Bold" }),
	font_size = 11.0,
	active_titlebar_bg = theme.titlebar,
	inactive_titlebar_bg = theme.titlebar_inactive,
}
config.cursor_blink_rate = 0
config.default_cursor_style = "SteadyBar"
config.scrollback_lines = 10000

-- Grey out inactive panes. Only text can change: the background is one gradient
-- for the whole window.
config.inactive_pane_hsb = { hue = 1.0, saturation = 0.35, brightness = 0.35 }

-- Dim unfocused windows so the focused one is obvious at a glance.
local UNFOCUSED_FOREGROUND_TEXT_HSB = { hue = 1.0, saturation = 0.25, brightness = 0.45 }
local UNFOCUSED_WINDOW_BACKGROUND_OPACITY = 0.88
-- Both dimmings multiply, so inactive panes get a light one here to stay legible.
local UNFOCUSED_INACTIVE_PANE_HSB = { hue = 1.0, saturation = 0.9, brightness = 0.8 }

-- get_config_overrides() hands back a copy, so the current value is never the
-- same table we last stored; compare the fields instead of the identity.
local function same_hsb(actual, expected)
	if actual == nil or expected == nil then
		return actual == expected
	end
	return actual.hue == expected.hue
		and actual.saturation == expected.saturation
		and actual.brightness == expected.brightness
end

wezterm.on("window-focus-changed", function(window)
	local overrides = window:get_config_overrides() or {}
	-- Changing window ends the resize mode.
	overrides.background = nil
	wezterm.GLOBAL.resize = nil
	local text_hsb, pane_hsb, opacity
	if not window:is_focused() then
		text_hsb = UNFOCUSED_FOREGROUND_TEXT_HSB
		pane_hsb = UNFOCUSED_INACTIVE_PANE_HSB
		opacity = UNFOCUSED_WINDOW_BACKGROUND_OPACITY
	end

	-- Only write when one of the values we own actually changes; a redundant
	-- set_config_overrides() call would trigger another config reload.
	if
		same_hsb(overrides.foreground_text_hsb, text_hsb)
		and same_hsb(overrides.inactive_pane_hsb, pane_hsb)
		and overrides.window_background_opacity == opacity
	then
		return
	end

	overrides.foreground_text_hsb = text_hsb
	overrides.inactive_pane_hsb = pane_hsb
	overrides.window_background_opacity = opacity
	window:set_config_overrides(overrides)
end)

-- Cheat sheet: F1 opens a searchable list; picking an entry runs it
-- (section headers and key-only hints are no-ops).
local act = wezterm.action
local NOP = act.Nop
-- nvim lives in Ubuntu: on Windows it has to go through wsl.exe like the shell.
local function nvim_args(...)
	local args = is_windows and { "wsl.exe", "--distribution", "Ubuntu-24.04", "--", "nvim" } or { "nvim" }
	for _, a in ipairs({ ... }) do
		table.insert(args, a)
	end
	return args
end

-- "Abrir com..." for paths: a plain click on a path (underlined on hover, via
-- the hyperlink rules below) or Ctrl+Shift+O on a selected one opens a menu
-- of apps. Accepts ~, relative paths (from the pane's cwd), quotes/backticks
-- around it and a trailing :line or :line:col. Ctrl+Shift+O with nothing
-- selected opens the nvim file picker. nvim splits close when nvim quits.
local PATH_SCHEME = "abrir-caminho:"
local IMAGE_EXT = { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true, bmp = true, avif = true, heic = true }

local function pane_cwd(pane)
	local url = pane:get_current_working_dir()
	return url and url.file_path or nil
end

-- Returns absolute path, line (or nil), kind ("dir", "file" or nil if missing).
local function resolve_path(text, cwd)
	text = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^[\"'`]+", ""):gsub("[\"'`,;:.]+$", "")
	local path, line = text:match("^(.-):(%d+)[:%d]*$")
	path = path or text
	if path:sub(1, 1) == "~" then
		path = wezterm.home_dir .. path:sub(2)
	elseif cwd and path:sub(1, 1) ~= "/" then
		path = cwd .. "/" .. path
	end
	path = path:gsub("/%./", "/"):gsub("/+$", "")
	if path == "" then
		path = "/"
	end
	local kind
	if pcall(wezterm.read_dir, path) then
		kind = "dir"
	else
		local f = io.open(path, "r")
		if f then
			f:close()
			kind = "file"
		end
	end
	return path, line, kind
end

local function spawn_bg(args)
	wezterm.background_child_process(args)
end

local function open_with_menu(window, pane, text)
	local cwd = pane_cwd(pane)
	local path, line, kind = resolve_path(text, cwd)
	if not kind then
		window:toast_notification("WezTerm", "Caminho não encontrado: " .. path, nil, 3000)
		return
	end
	local dir = kind == "dir" and path or path:match("^(.*)/[^/]*$")
	if dir == "" then
		dir = "/"
	end
	local nvim_target = line and { "+" .. line, path } or { path }
	local ext = (path:match("%.([%w]+)$") or ""):lower()

	local options = {
		{ "NeoVim ao lado", act.SplitPane({ direction = "Right", command = { args = nvim_args(table.unpack(nvim_target)), cwd = dir } }) },
		{ "NeoVim em nova aba", act.SpawnCommandInNewTab({ args = nvim_args(table.unpack(nvim_target)), cwd = dir }) },
	}
	if not is_windows then
		if kind == "dir" then
			table.insert(options, { "Arquivos", function() spawn_bg({ "nautilus", "--new-window", path }) end })
		else
			table.insert(options, { "Mostrar em Arquivos", function() spawn_bg({ "nautilus", "--select", path }) end })
			if IMAGE_EXT[ext] then
				table.insert(options, 1, { "Visualizador de imagens", function() spawn_bg({ "loupe", path }) end })
			else
				table.insert(options, { "App padrão", function() spawn_bg({ "xdg-open", path }) end })
			end
		end
		table.insert(options, { "VS Code", function() spawn_bg({ "code", "-g", path .. (line and (":" .. line) or "") }) end })
	end
	table.insert(options, { "Terminal nesta pasta (ao lado)", act.SplitPane({ direction = "Right", command = { cwd = dir } }) })
	table.insert(options, { "Copiar caminho", function(w) w:copy_to_clipboard(path) end })

	local choices = {}
	for i, o in ipairs(options) do
		choices[i] = { id = tostring(i), label = o[1] }
	end
	window:perform_action(
		act.InputSelector({
			title = "Abrir com... " .. path:gsub("^" .. wezterm.home_dir:gsub("%p", "%%%0"), "~"),
			choices = choices,
			action = wezterm.action_callback(function(w, p, id)
				if not id then
					return
				end
				local chosen = options[tonumber(id)][2]
				if type(chosen) == "function" then
					chosen(w, p)
				else
					w:perform_action(chosen, p)
				end
			end),
		}),
		pane
	)
end

local function open_selection(window, pane)
	local text = window:get_selection_text_for_pane(pane) or ""
	if text:match("^%s*$") then
		window:perform_action(
			act.SplitPane({ direction = "Right", command = { args = nvim_args("+lua Snacks.picker.files()"), cwd = pane_cwd(pane) } }),
			pane
		)
	else
		open_with_menu(window, pane, text)
	end
end

wezterm.on("open-uri", function(window, pane, uri)
	if uri:sub(1, #PATH_SCHEME) == PATH_SCHEME then
		open_with_menu(window, pane, uri:sub(#PATH_SCHEME + 1))
		return false
	end
end)

-- Paths become clickable like URLs: absolute, ~/ and ./ ones, and relative ones
-- with an extension or trailing slash (a/b.txt, src/). They must start a word,
-- so URLs, dates and e/ou are left alone.
config.hyperlink_rules = wezterm.default_hyperlink_rules()
table.insert(config.hyperlink_rules, {
	regex = [[(?:^|[\s"'`(\[=])((?:~|\.{1,2})?/[\w.@%+~-]+(?:/[\w.@%+~-]+)*/?(?::\d+)*)]],
	format = PATH_SCHEME .. "$1",
	highlight = 1,
})
table.insert(config.hyperlink_rules, {
	regex = [[(?:^|[\s"'`(\[=])([A-Za-z_.@][\w.@%+-]*/(?:[\w.@%+~-]+/)*(?:[\w@%+~-]*\.[A-Za-z]\w*|[\w.@%+~-]+/)(?::\d+)*)]],
	format = PATH_SCHEME .. "$1",
	highlight = 1,
})

-- An explicit tab title wins over the active pane's title; an empty one goes
-- back to automatic.
local rename_tab = act.PromptInputLine({
	description = "Nome da aba (vazio = automático, Esc cancela)",
	action = wezterm.action_callback(function(window, _, line)
		if line then
			window:active_tab():set_title(line)
		end
	end),
})

local pick_theme = wezterm.action_callback(function(window, pane)
	local chosen = themes.choice()
	local choices = {}
	for i, choice in ipairs(themes.CHOICES) do
		choices[i] = { id = choice.id, label = (choice.id == chosen and "● " or "  ") .. choice.label }
	end
	window:perform_action(
		act.InputSelector({
			title = "Tema",
			description = "Enter aplica, Esc cancela",
			choices = choices,
			action = wezterm.action_callback(function(w, _, id)
				if not id then
					return
				end
				local ok, err = themes.choose(id)
				if not ok then
					w:toast_notification("WezTerm", "Não foi possível salvar o tema: " .. err, nil, 4000)
					return
				end
				wezterm.reload_configuration()
			end),
		}),
		pane
	)
end)

-- Periodic work. update-status stops firing in an idle window, hence the timer.
-- It has to start from an event, and a full reload brings a new Lua state with
-- its own timer.
local TICK_SECONDS = 5
local tick_tasks = {}
local ticking = false
local function tick(generation)
	wezterm.time.call_after(TICK_SECONDS, function()
		if wezterm.GLOBAL.tick_generation ~= generation then
			return
		end
		for _, task in ipairs(tick_tasks) do
			local ok, err = pcall(task)
			if not ok then
				wezterm.log_error("tarefa periódica: " .. tostring(err))
			end
		end
		tick(generation)
	end)
end
local function start_ticking()
	if not ticking then
		ticking = true
		wezterm.GLOBAL.tick_generation = (wezterm.GLOBAL.tick_generation or 0) + 1
		tick(wezterm.GLOBAL.tick_generation)
	end
end
wezterm.on("window-config-reloaded", start_ticking)
wezterm.on("update-status", start_ticking)

-- Follow the clock, and choices made in another WezTerm process.
table.insert(tick_tasks, function()
	if themes.current() ~= theme_name and not wezterm.GLOBAL.resize then
		wezterm.reload_configuration()
	end
end)

-- Lua cannot move an existing pane into a split, only the CLI can. WezTerm
-- detaches the pane before splitting and drops it if the split then fails, so
-- refuse targets with no room.
local MIN_SPLIT_CELLS = 5
local WEZTERM_CLI = wezterm.executable_dir .. (is_windows and "\\wezterm.exe" or "/wezterm")
local function move_pane_beside(window, pane, target, side)
	local dims = target:get_dimensions()
	local room = (side == "left" or side == "right") and dims.cols or dims.viewport_rows
	if room < MIN_SPLIT_CELLS then
		window:toast_notification("WezTerm", "Painel pequeno demais para dividir", nil, 4000)
		return false
	end
	local args = {
		WEZTERM_CLI,
		"cli", "split-pane", "--" .. side,
		"--pane-id", tostring(target:pane_id()),
		"--move-pane-id", tostring(pane:pane_id()),
	}
	local ok, _, stderr = wezterm.run_child_process(args)
	if not ok then
		wezterm.log_error("split-pane: " .. stderr)
		window:toast_notification("WezTerm", "Não foi possível mover o painel", nil, 4000)
	end
	return ok
end

local detach_pane = wezterm.action_callback(function(_, pane)
	if #pane:tab():panes() > 1 then
		pane:move_to_new_tab()
		pane:activate()
	end
end)

local bring_pane = wezterm.action_callback(function(window, pane)
	local choices = {}
	for _, info in ipairs(window:mux_window():tabs_with_info()) do
		if not info.is_active then
			local name = info.tab:get_title()
			for _, other in ipairs(info.tab:panes()) do
				local label = "Aba " .. (info.index + 1) .. (name ~= "" and " (" .. name .. ")" or "")
				table.insert(choices, { id = tostring(other:pane_id()), label = label .. "  " .. other:get_title() })
			end
		end
	end
	if #choices == 0 then
		window:toast_notification("WezTerm", "Não há painéis em outras abas", nil, 4000)
		return
	end
	window:perform_action(
		act.InputSelector({
			title = "Trazer painel",
			choices = choices,
			fuzzy = true,
			action = wezterm.action_callback(function(win, target, id)
				local moved = id and wezterm.mux.get_pane(tonumber(id))
				if moved then
					move_pane_beside(win, moved, wezterm.mux.get_pane(target:pane_id()), "right")
					moved:activate()
				end
			end),
		}),
		pane
	)
end)

local OPPOSITE = { left = "right", right = "left", top = "bottom", bottom = "top" }

-- The neighbour to move around so the pane ends up on side `wanted` of it.
-- Prefers one sharing the whole edge, then the one lying in the wanted
-- direction, then the longest stretch of shared edge. Nil when the pane is
-- already there.
-- (Moving around the whole tab would need --top-level, which miscalculates
-- sizes and loses panes when moving within a tab.)
local function find_pivot(infos, me, wanted)
	local best
	local function overlap(a, a_len, b, b_len)
		return math.min(a + a_len, b + b_len) - math.max(a, b)
	end
	for _, o in ipairs(infos) do
		local side
		-- Neighbours are one divider cell apart.
		if o.left + o.width + 1 == me.left then
			side = "right"
		elseif me.left + me.width + 1 == o.left then
			side = "left"
		elseif o.top + o.height + 1 == me.top then
			side = "bottom"
		elseif me.top + me.height + 1 == o.top then
			side = "top"
		end
		if side and side ~= wanted then
			local shared, exact
			if side == "left" or side == "right" then
				shared = overlap(o.top, o.height, me.top, me.height)
				exact = o.top == me.top and o.height == me.height
			else
				shared = overlap(o.left, o.width, me.left, me.width)
				exact = o.left == me.left and o.width == me.width
			end
			local score = shared + (exact and 20000 or 0) + (side == OPPOSITE[wanted] and 10000 or 0)
			if shared > 0 and (not best or score > best.score) then
				best = { pane = o.pane, exact = exact, score = score }
			end
		end
	end
	return best
end

local function rect(info)
	return { left = info.left, top = info.top, right = info.left + info.width, bottom = info.top + info.height }
end

local function rects_by_id(tab)
	local rects = {}
	for _, info in ipairs(tab:panes_with_info()) do
		rects[info.pane:pane_id()] = rect(info)
	end
	return rects
end

-- Two focus changes in flight at once make WezTerm bounce between both panes
-- forever, hanging it. Let each one settle.
local FOCUS_SETTLE_MS = 5
local function focus_pane(pane)
	local active = pane:tab():active_pane()
	if active and active:pane_id() == pane:pane_id() then
		return
	end
	wezterm.sleep_ms(FOCUS_SETTLE_MS)
	pane:activate()
	wezterm.sleep_ms(FOCUS_SETTLE_MS)
end

local function adjust_pane(id, horizontal, delta)
	local direction = horizontal and (delta > 0 and "Right" or "Left") or (delta > 0 and "Down" or "Up")
	-- The CLI resizes around the active pane.
	focus_pane(wezterm.mux.get_pane(id))
	wezterm.run_child_process({
		WEZTERM_CLI, "cli", "adjust-pane-size",
		"--pane-id", tostring(id), "--amount", tostring(math.abs(delta)), direction,
	})
end

local function union(a, b)
	return {
		left = math.min(a.left, b.left),
		top = math.min(a.top, b.top),
		right = math.max(a.right, b.right),
		bottom = math.max(a.bottom, b.bottom),
	}
end

-- Sizes the panes go through during a run of moves, for repaint_cropped.
local size_log = {}
local function log_sizes(tab)
	for id, now in pairs(rects_by_id(tab)) do
		size_log[id] = size_log[id] or {}
		table.insert(size_log[id], { w = now.right - now.left, h = now.bottom - now.top })
	end
end

-- WezTerm lets a divider squeeze a nested pane to nothing. No divider may be
-- moved without checking this first.
local MIN_PANE_CELLS = 2
local EDGES = { "left", "right", "top", "bottom" }

local function span(r, horizontal)
	return horizontal and r.right - r.left or r.bottom - r.top
end

-- How every edge moves per cell when `id` is resized right/down, learnt by
-- nudging one cell and back. Nil when nothing moves or a pane is too small.
local function probe_effect(tab, id, horizontal)
	local before = rects_by_id(tab)
	for _, r in pairs(before) do
		if span(r, horizontal) < MIN_PANE_CELLS then
			return nil
		end
	end
	adjust_pane(id, horizontal, 1)
	log_sizes(tab)
	local after = rects_by_id(tab)
	local effect, any = {}, false
	for pane_id, was in pairs(before) do
		effect[pane_id] = {}
		for _, edge in ipairs(EDGES) do
			effect[pane_id][edge] = after[pane_id][edge] - was[edge]
			any = any or effect[pane_id][edge] ~= 0
		end
	end
	if not any then
		return nil
	end
	adjust_pane(id, horizontal, -1)
	log_sizes(tab)
	return effect
end

-- The longest step up to `cells` (signed) that leaves every pane some room.
local function safe_step(rects, effect, horizontal, cells)
	local limit = math.abs(cells)
	local sign = cells < 0 and -1 or 1
	for id, r in pairs(rects) do
		if span(effect[id], horizontal) * sign < 0 then
			limit = math.min(limit, math.max(0, span(r, horizontal) - MIN_PANE_CELLS))
		end
	end
	return sign * limit
end

-- Solves sum(cells[i] * effects[i]) = wanted by elimination; nil if it cannot.
local function solve(effects, wanted)
	local n, rows = #effects, {}
	for id, edges in pairs(wanted) do
		for edge, delta in pairs(edges) do
			local row = { [n + 1] = delta }
			for i = 1, n do
				row[i] = effects[i].effect[id][edge]
			end
			table.insert(rows, row)
		end
	end
	local at, lead = 1, {}
	for col = 1, n do
		for r = at, #rows do
			if math.abs(rows[r][col]) > 1e-6 then
				rows[at], rows[r] = rows[r], rows[at]
				for other = 1, #rows do
					if other ~= at then
						local factor = rows[other][col] / rows[at][col]
						for c = col, n + 1 do
							rows[other][c] = rows[other][c] - factor * rows[at][c]
						end
					end
				end
				lead[col] = at
				at = at + 1
				break
			end
		end
	end
	for r = at, #rows do
		if math.abs(rows[r][n + 1]) > 1e-6 then
			return nil
		end
	end
	local cells = {}
	for col = 1, n do
		cells[col] = lead[col] and math.floor(rows[lead[col]][n + 1] / rows[lead[col]][col] + 0.5) or 0
	end
	return cells
end

-- WezTerm hands the room of a moved pane to whichever pane is next to it in its
-- split tree. Put the dividers back so every pane matches `targets` (pane id ->
-- edges; missing edges are free). Layouts that dividers cannot reach (a swap
-- across a 2x2 grid) stay as they are.
local function fit_layout(tab, targets)
	for axis = 1, 2 do
		local horizontal = axis == 1
		local first, last = "left", "right"
		if not horizontal then
			first, last = "top", "bottom"
		end
		local rects = rects_by_id(tab)
		local wanted, off = {}, false
		for id, now in pairs(rects) do
			wanted[id] = {}
			for _, edge in ipairs({ first, last }) do
				if targets[id][edge] then
					wanted[id][edge] = targets[id][edge] - now[edge]
					off = off or wanted[id][edge] ~= 0
				end
			end
		end
		if off then
			local effects, seen, cells = {}, {}, nil
			for _, info in ipairs(tab:panes_with_info()) do
				local id = info.pane:pane_id()
				local effect = probe_effect(tab, id, horizontal)
				if effect then
					local key = {}
					for _, other in ipairs(tab:panes_with_info()) do
						local e = effect[other.pane:pane_id()]
						table.insert(key, e[first] .. "," .. e[last])
					end
					key = table.concat(key, " ")
					if not seen[key] then
						seen[key] = true
						table.insert(effects, { id = id, effect = effect })
						cells = solve(effects, wanted)
						if cells then
							break
						end
					end
				end
			end
			-- A divider may have to wait for another to make room.
			local progress = cells ~= nil
			while progress do
				progress = false
				for i, e in ipairs(effects) do
					local step = safe_step(rects_by_id(tab), e.effect, horizontal, cells[i])
					if step ~= 0 then
						adjust_pane(e.id, horizontal, step)
						log_sizes(tab)
						cells[i] = cells[i] - step
						progress = true
					end
				end
			end
		end
	end
end

-- Put `pane` on `side` of `other`, both in the same tab.
local function arrange(window, tab, pane, other, side)
	-- WezTerm looks the target up by its index from before the move, so the
	-- moved pane must come after the target.
	local moved = false
	for _, info in ipairs(tab:panes_with_info()) do
		local id = info.pane:pane_id()
		if id == other:pane_id() then
			moved = move_pane_beside(window, pane, other, side)
			break
		elseif id == pane:pane_id() then
			moved = move_pane_beside(window, other, pane, OPPOSITE[side])
			break
		end
	end
	log_sizes(tab)
	return moved
end

-- A pane squeezed and then restored had its screen cropped, but its program may
-- only see the size it already had and not repaint. Give those panes a size one
-- cell off, and pause at every step so each one is noticed. `sizes` is every size each pane went
-- through, in order.
local REPAINT_MS = 80
local function repaint_cropped(tab, sizes)
	local function size_of(id)
		local now = rects_by_id(tab)[id]
		return now.right - now.left, now.bottom - now.top
	end
	local cropped = {}
	for id in pairs(rects_by_id(tab)) do
		local w, h = size_of(id)
		local fitted, hit = false, false
		for _, was in ipairs(sizes[id] or {}) do
			hit = hit or (fitted and (was.w < w or was.h < h))
			fitted = fitted or (was.w == w and was.h == h)
		end
		if hit then
			table.insert(cropped, { id = id, w = w, h = h })
		end
	end

	local undo = {}
	local function shake(pane)
		for _, horizontal in ipairs({ true, false }) do
			for _, delta in ipairs({ 1, -1 }) do
				local w, h = size_of(pane.id)
				if w ~= pane.w or h ~= pane.h then
					return
				end
				local roomy = true
				for _, other in pairs(rects_by_id(tab)) do
					roomy = roomy and span(other, horizontal) > MIN_PANE_CELLS
				end
				if roomy then
					adjust_pane(pane.id, horizontal, delta)
					wezterm.sleep_ms(REPAINT_MS)
					table.insert(undo, { pane.id, horizontal, -delta })
				end
			end
		end
	end
	for _, pane in ipairs(cropped) do
		shake(pane)
	end
	for i = #undo, 1, -1 do
		adjust_pane(table.unpack(undo[i]))
		wezterm.sleep_ms(REPAINT_MS)
	end
end

local function place_pane_now(window, pane, side)
	local tab = pane:tab()
	tab:set_zoomed(false)
	local infos = tab:panes_with_info()
	local me
	for _, info in ipairs(infos) do
		if info.pane:pane_id() == pane:pane_id() then
			me = info
		end
	end
	local pivot = me and find_pivot(infos, me, side)
	if not pivot then
		return
	end
	if not pivot.exact then
		arrange(window, tab, pane, pivot.pane, side)
		focus_pane(pane)
		return
	end

	-- The two panes share the room they had together; nobody else changes size.
	local targets = rects_by_id(tab)
	local mine, theirs = targets[me.pane:pane_id()], targets[pivot.pane:pane_id()]
	local both = union(mine, theirs)
	local pair = { me.pane:pane_id(), pivot.pane:pane_id() }
	local was_row = mine.top == theirs.top and mine.bottom == theirs.bottom
	local to_row = side == "left" or side == "right"
	local function set_pair(row)
		local edges = row and { top = both.top, bottom = both.bottom } or { left = both.left, right = both.right }
		targets[pair[1]], targets[pair[2]] = edges, edges
	end

	local moved = arrange(window, tab, pane, pivot.pane, side)
	-- Swapping along the same axis is enough when the two were split from each
	-- other. If the rest of the tab changed they were not, and the divider around
	-- the pair is only reachable while the pair is split across the other axis.
	local room = was_row and me.height or me.width
	if moved and was_row == to_row and room >= MIN_SPLIT_CELLS then
		local intact = true
		for id, now in pairs(rects_by_id(tab)) do
			if id ~= pair[1] and id ~= pair[2] then
				for edge, want in pairs(targets[id]) do
					intact = intact and now[edge] == want
				end
			end
		end
		if not intact and arrange(window, tab, pane, pivot.pane, to_row and "bottom" or "right") then
			set_pair(not to_row)
			fit_layout(tab, targets)
			moved = arrange(window, tab, pane, pivot.pane, side)
		end
	end
	if moved then
		set_pair(to_row)
		if was_row == to_row then
			-- A swap keeps each pane's own size.
			local first, last = "left", "right"
			if not to_row then
				first, last = "top", "bottom"
			end
			local size = mine[last] - mine[first]
			local edges, rest = {}, {}
			for k, v in pairs(targets[pair[1]]) do
				edges[k], rest[k] = v, v
			end
			edges[first] = side == first and both[first] or both[last] - size
			edges[last] = edges[first] + size
			rest[first] = side == first and edges[last] + 1 or both[first]
			rest[last] = side == first and both[last] or edges[first] - 1
			targets[pair[1]], targets[pair[2]] = edges, rest
		end
		fit_layout(tab, targets)
	end
	focus_pane(pane)
end

-- Moves run child processes, so keys pressed meanwhile wait for their turn.
local pending_moves = {}
local moving = false
local function place_pane(side)
	return wezterm.action_callback(function(window, pane)
		table.insert(pending_moves, { window = window, pane = pane, side = side })
		if moving then
			return
		end
		moving = true
		size_log = {}
		while #pending_moves > 0 do
			local move = table.remove(pending_moves, 1)
			local ok, err = pcall(function()
				local tab = move.pane:tab()
				log_sizes(tab)
				place_pane_now(move.window, move.pane, move.side)
				if #pending_moves == 0 then
					repaint_cropped(tab, size_log)
					size_log = {}
					focus_pane(move.pane)
				end
			end)
			if not ok then
				wezterm.log_error("mover painel: " .. tostring(err))
			end
		end
		moving = false
	end)
end
local place_left = place_pane("left")
local place_right = place_pane("right")
local place_above = place_pane("top")
local place_below = place_pane("bottom")

-- Resize mode paints a band behind the dividers the arrows move. WezTerm cannot
-- colour a single split line, so the bands are extra background layers.
local RESIZE_BAND_COLOR = theme.highlight
local RESIZE_BAND_PX = 6
-- Fancy tab bar height at 96 dpi; it follows window_frame.font_size.
local TAB_BAR_PX = 30
-- A tap moves one cell. Holding starts gliding after HOLD_SECONDS, well before
-- the system's key repeat, and speeds up from MIN to MAX cells per second.
local HOLD_SECONDS = 0.12
local GLIDE_MIN_SPEED = 20
local GLIDE_MAX_SPEED = 140
local GLIDE_RAMP_SECONDS = 1.0
local FRAME_SECONDS = 0.008
-- Repeats already queued when the key is released must not count as a new tap.
local REPEAT_TAIL_SECONDS = 0.06
-- Presses closer than this are the system repeating a held key.
local REPEAT_GAP_SECONDS = 0.1
-- No system starts repeating a key sooner than this: earlier presses are taps.
local REPEAT_DELAY_SECONDS = 0.2

-- Nothing in the API says which divider a pane resizes, so probe it. Returns
-- the pane ids on each side of it and those that shrink either way, or nil.
local function probe_divider(tab, pane, horizontal)
	local first, last = "left", "right"
	if not horizontal then
		first, last = "top", "bottom"
	end
	local effect = probe_effect(tab, pane:pane_id(), horizontal)
	if not effect then
		return nil
	end
	local rects = rects_by_id(tab)
	-- Dividers nested on the far side shift along; the real one is the first.
	local line = math.huge
	for id, r in pairs(rects) do
		if effect[id][last] ~= 0 then
			line = math.min(line, r[last])
		end
	end
	local divider = { horizontal = horizontal, before = {}, after = {}, shrink_forward = {}, shrink_back = {} }
	for id, r in pairs(rects) do
		if r[last] == line and effect[id][last] ~= 0 then
			table.insert(divider.before, id)
		elseif r[first] == line + 1 and effect[id][first] ~= 0 then
			table.insert(divider.after, id)
		end
		local growth = span(effect[id], horizontal)
		if growth ~= 0 then
			table.insert(growth < 0 and divider.shrink_forward or divider.shrink_back, id)
		end
	end
	return divider
end

-- Config reloads start a fresh Lua state, so the mode lives in GLOBAL. Each
-- redraw reloads the config, which would drop an active key table and leak keys
-- to the shell: the mode's keys are part of config.keys instead (see below).
local function resize_state(window)
	local state = wezterm.GLOBAL.resize
	return state and state.window == window:window_id() and state or nil
end

-- `cells` cut down so that no pane vanishes.
local function safe_cells(window, pane, direction, cells)
	local horizontal = direction == "Left" or direction == "Right"
	local forward = direction == "Right" or direction == "Down"
	local rects = rects_by_id(pane:tab())
	for _, divider in ipairs(resize_state(window).dividers) do
		if divider.horizontal == horizontal then
			for _, id in ipairs(forward and divider.shrink_forward or divider.shrink_back) do
				if not rects[id] then
					return 0
				end
				cells = math.min(cells, math.max(0, span(rects[id], horizontal) - MIN_PANE_CELLS))
			end
			return cells
		end
	end
	return 0
end

local function band_layer(window, tab, divider)
	local rects = rects_by_id(tab)
	local a, b
	for _, id in ipairs(divider.before) do
		if not rects[id] then
			return nil
		end
		a = a and union(a, rects[id]) or rects[id]
	end
	for _, id in ipairs(divider.after) do
		if not rects[id] then
			return nil
		end
		b = b and union(b, rects[id]) or rects[id]
	end
	if not a or not b then
		return nil
	end
	local size = tab:get_size()
	local cell_w, cell_h = size.pixel_width / size.cols, size.pixel_height / size.rows
	local x0, y0 = config.window_padding.left, config.window_padding.top
	if #window:mux_window():tabs() > 1 then
		y0 = y0 + math.floor(TAB_BAR_PX * window:get_dimensions().dpi / 96 + 0.5)
	end
	local both = union(a, b)
	local layer = { source = { Color = RESIZE_BAND_COLOR }, repeat_x = "NoRepeat", repeat_y = "NoRepeat" }
	if divider.horizontal then
		layer.width = RESIZE_BAND_PX
		layer.height = math.floor((both.bottom - both.top) * cell_h)
		layer.horizontal_offset = math.floor(x0 + (a.right + 0.5) * cell_w - RESIZE_BAND_PX / 2)
		layer.vertical_offset = math.floor(y0 + both.top * cell_h)
	else
		layer.width = math.floor((both.right - both.left) * cell_w)
		layer.height = RESIZE_BAND_PX
		layer.horizontal_offset = math.floor(x0 + both.left * cell_w)
		layer.vertical_offset = math.floor(y0 + (a.bottom + 0.5) * cell_h - RESIZE_BAND_PX / 2)
	end
	return layer
end

local function draw_bands(window, pane)
	local layers = {}
	for _, divider in ipairs(resize_state(window).dividers) do
		table.insert(layers, band_layer(window, pane:tab(), divider))
	end
	local overrides = window:get_config_overrides() or {}
	overrides.background = #layers > 0 and layers or nil
	window:set_config_overrides(overrides)
end

local function leave_resize(window)
	wezterm.GLOBAL.resize = nil
	local overrides = window:get_config_overrides() or {}
	overrides.background = nil
	window:set_config_overrides(overrides)
end

local function enter_resize(window, pane)
	local tab = pane:tab()
	tab:set_zoomed(false)
	local dividers = {}
	for _, horizontal in ipairs({ true, false }) do
		table.insert(dividers, probe_divider(tab, pane, horizontal))
	end
	if #dividers > 0 then
		wezterm.GLOBAL.resize = { window = window:window_id(), pane = pane:pane_id(), dividers = dividers }
		draw_bands(window, pane)
	end
end

local function now_seconds()
	return tonumber(wezterm.time.now():format("%s%.f"))
end

-- WezTerm has no key-release event, so a helper reports through a file whether
-- the key is still down (X11 only; elsewhere key repeats keep the glide alive).
local watch_count = 0
local function watch_key(key)
	if is_windows then
		return nil
	end
	watch_count = watch_count + 1
	local dir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
	local path = string.format("%s/wezterm-key-%d-%d", dir, math.floor(now_seconds() * 1000), watch_count)
	local keysym = key:gsub("Arrow$", "")
	wezterm.background_child_process({ "python3", "-IS", wezterm.config_dir .. "/key-watch.py", keysym, path })
	return path
end

local holds = {}
local released_at = {}
local REVERSE = { Left = "Right", Right = "Left", Up = "Down", Down = "Up" }

local function release(direction, now)
	if holds[direction] and holds[direction].watch then
		os.remove(holds[direction].watch)
	end
	if holds[direction] and now - holds[direction].since > REPEAT_DELAY_SECONDS then
		released_at[direction] = now
	end
	holds[direction] = nil
end

local function still_held(hold, now)
	local file = hold.watch and io.open(hold.watch, "r")
	if file then
		local state = file:read("*a")
		file:close()
		hold.seen_down = hold.seen_down or state == "down"
		if state == "down" then
			return true
		elseif hold.seen_down then
			return false
		end
	end
	-- No word from the helper: only key repeats prove the key is held.
	if hold.repeated then
		return now - hold.repeated < REPEAT_GAP_SECONDS
	end
	return not file and now - hold.since < 0.6
end

-- Whole cells the glide covers since the last frame.
local function glide_cells(hold, now)
	local held = now - hold.since - HOLD_SECONDS
	local proven = hold.seen_down or hold.repeated
	if held <= 0 or not proven then
		hold.at = now
		return 0
	end
	local ramp = math.min(1, held / GLIDE_RAMP_SECONDS)
	local speed = GLIDE_MIN_SPEED + (GLIDE_MAX_SPEED - GLIDE_MIN_SPEED) * ramp * ramp
	local distance = hold.carry + speed * (now - hold.at)
	hold.at = now
	hold.carry = distance % 1
	return math.floor(distance)
end

-- Divider and band move in the same frame: the reload that repaints the band
-- blocks the window until both are in place.
local stepping = false
local function resize_step(window, pane)
	-- The pane may have closed meanwhile; never leave `stepping` stuck.
	local ok, err = pcall(function()
		local now, moved = now_seconds(), false
		for _, direction in ipairs({ "Left", "Right", "Up", "Down" }) do
			local hold = holds[direction]
			if hold then
				local cells = hold.taps
				hold.taps = 0
				if not resize_state(window) or not still_held(hold, now) then
					release(direction, now)
				else
					cells = cells + glide_cells(hold, now)
				end
				cells = cells > 0 and resize_state(window) and safe_cells(window, pane, direction, cells) or 0
				if cells > 0 then
					window:perform_action(act.AdjustPaneSize({ direction, cells }), pane)
					moved = true
				end
			end
		end
		if moved then
			draw_bands(window, pane)
		end
	end)
	if not ok then
		wezterm.log_error("redimensionar: " .. tostring(err))
		for direction in pairs(REVERSE) do
			release(direction, 0)
		end
	end
	if not next(holds) then
		stepping = false
		return
	end
	wezterm.time.call_after(FRAME_SECONDS, function()
		resize_step(window, pane)
	end)
end

local function resize_by(window, pane, press)
	local direction, now = press.direction, now_seconds()
	local hold, taps = holds[direction], 1
	if hold and now - hold.since < REPEAT_DELAY_SECONDS then
		taps = hold.taps + 1
		release(direction, now)
	elseif hold then
		if not hold.seen_down then
			if now - hold.pressed < REPEAT_GAP_SECONDS then
				hold.repeated = now
			else
				hold.taps = hold.taps + 1
			end
			hold.pressed = now
		end
		return
	end
	if now - (released_at[direction] or 0) < REPEAT_TAIL_SECONDS then
		return
	end
	release(REVERSE[direction], now)
	holds[direction] = { since = now, at = now, pressed = now, carry = 0, taps = taps, watch = watch_key(press.key) }
	if not stepping then
		stepping = true
		resize_step(window, pane)
	end
end

local function resize_neighbour(window, pane, direction)
	window:perform_action(act.ActivatePaneDirection(direction), pane)
	enter_resize(window, pane:tab():active_pane())
end

-- Switching tab or pane some other way ends the mode.
wezterm.on("update-status", function(window, pane)
	local state = resize_state(window)
	if state and state.pane ~= pane:pane_id() then
		leave_resize(window)
	end
end)

local CHEATSHEET = {
	{ "── ABAS ──", NOP },
	{ "Nova aba                      Ctrl+Shift+T", act.SpawnTab("CurrentPaneDomain") },
	{ "Fechar aba                    Ctrl+Shift+W", act.CloseCurrentTab({ confirm = true }) },
	{ "Próxima aba                   Ctrl+Tab", act.ActivateTabRelative(1) },
	{ "Aba anterior                  Ctrl+Shift+Tab", act.ActivateTabRelative(-1) },
	{ "Renomear aba                  Ctrl+Shift+F2", rename_tab },
	{ "Mover aba p/ direita          Ctrl+Shift+PgDn", act.MoveTabRelative(1) },
	{ "Mover aba p/ esquerda         Ctrl+Shift+PgUp", act.MoveTabRelative(-1) },
	{ "Ir direto p/ aba N (1-9)      Alt+1 … Alt+9", NOP },

	{ "── PAINÉIS ──", NOP },
	{ "Dividir lado a lado           Ctrl+Shift+Alt+%", act.SplitHorizontal({ domain = "CurrentPaneDomain" }) },
	{ "Dividir um embaixo do outro   Ctrl+Shift+Alt+\"", act.SplitVertical({ domain = "CurrentPaneDomain" }) },
	{ "Fechar painel                 Ctrl+Shift+Q  (ou exit / Ctrl+D)", act.CloseCurrentPane({ confirm = true }) },
	{ "Foco: esquerda                Ctrl+Shift+←", act.ActivatePaneDirection("Left") },
	{ "Foco: direita                 Ctrl+Shift+→", act.ActivatePaneDirection("Right") },
	{ "Foco: cima                    Ctrl+Shift+↑", act.ActivatePaneDirection("Up") },
	{ "Foco: baixo                   Ctrl+Shift+↓", act.ActivatePaneDirection("Down") },
	{ "Escolher painel por letra     (seletor)", act.PaneSelect({ mode = "Activate" }) },
	{ "Redimensionar (modo)          Ctrl+Shift+E → h/j/k/l, Esc sai", wezterm.action_callback(enter_resize) },
	{ "Zoom no painel (alterna)      Ctrl+Shift+Z", act.TogglePaneZoomState },
	{ "Mover painel: esquerda        Alt+Shift+←", place_left },
	{ "Mover painel: direita         Alt+Shift+→", place_right },
	{ "Mover painel: cima            Alt+Shift+↑", place_above },
	{ "Mover painel: baixo           Alt+Shift+↓", place_below },
	{ "Separar painel em nova aba    Alt+Shift+PgUp", detach_pane },
	{ "Trazer painel de outra aba    Alt+Shift+PgDn", bring_pane },

	{ "── TEXTO E BUSCA ──", NOP },
	{ "Copiar                        Ctrl+Shift+C", NOP },
	{ "Colar                         Ctrl+Shift+V", act.PasteFrom("Clipboard") },
	{ "Copy mode (seleção vim)       Ctrl+Shift+X", act.ActivateCopyMode },
	{ "   dentro: mover              h j k l · w b e · 0 $ · gg G", act.ActivateCopyMode },
	{ "   dentro: selecionar         v char · V linha · Ctrl+v bloco", act.ActivateCopyMode },
	{ "   dentro: copiar / sair      y copia e sai · Esc sai · / busca", act.ActivateCopyMode },
	{ "Abrir link                    Ctrl+clique", NOP },
	{ "Quick select (URLs/hashes)    Ctrl+Shift+Space", act.QuickSelect },
	{ "Buscar no scrollback          Ctrl+Shift+F", act.Search({ CaseInSensitiveString = "" }) },
	{ "Rolar página p/ cima          Shift+PgUp", act.ScrollByPage(-1) },
	{ "Rolar página p/ baixo         Shift+PgDn", act.ScrollByPage(1) },
	{ "Limpar scrollback             Ctrl+Shift+K", act.ClearScrollback("ScrollbackOnly") },
	{ "Seletor Unicode / emoji       Ctrl+Shift+U", act.CharSelect },

	{ "── JANELA E FONTE ──", NOP },
	{ "Escolher tema                 Ctrl+Shift+F3", pick_theme },
	{ "Aumentar fonte                Ctrl+=", act.IncreaseFontSize },
	{ "Diminuir fonte                Ctrl+-", act.DecreaseFontSize },
	{ "Resetar fonte                 Ctrl+0", act.ResetFontSize },
	{ "Tela cheia                    Alt+Enter", act.ToggleFullScreen },

	{ "── NEOVIM ──", NOP },
	{ "Abrir nvim em nova aba        nvim [arquivo]", act.SpawnCommandInNewTab({ args = nvim_args() }) },
	{ "Abrir arquivo (busca)         nvim → Espaço f", act.SpawnCommandInNewTab({ args = nvim_args("+lua Snacks.picker.files()") }) },
	{ "Abrir caminho com...          clique no caminho, ou selecione + Ctrl+Shift+O", wezterm.action_callback(open_selection) },
	{ "Atalhos do Vim                F1 dentro do nvim", NOP },
	{ "Editar comando do shell       Ctrl+X Ctrl+E", NOP },
	{ "Ver atalhos do leader         Espaço (espera o popup)", NOP },
	{ "   modos                      i escreve · Esc volta e SALVA · v seleciona", NOP },
	{ "   editar                     u desfaz · Ctrl+R refaz · dd corta linha · yy copia · p cola", NOP },
	{ "   buscar no arquivo          /texto · n próximo · N anterior", NOP },
	{ "   selecionar tudo            Ctrl+A", NOP },
	{ "   sair                       :q · :q! descarta · :wq salva e sai", NOP },
	{ "   arquivos                   Espaço f busca · Espaço e navegador (Oil) · Espaço b buffers", NOP },
	{ "   texto no projeto           Espaço s (grep)", NOP },
	{ "   git                        Espaço g Neogit · gd vai p/ definição", NOP },

	{ "── GERAL ──", NOP },
	{ "Paleta de comandos            Ctrl+Shift+P", act.ActivateCommandPalette },
	{ "Recarregar config             Ctrl+Shift+R", act.ReloadConfiguration },
	{ "Debug overlay (Lua)           Ctrl+Shift+L", act.ShowDebugOverlay },
	{ "Esta lista                    F1", NOP },
}

-- Ctrl+click opens links, including inside TUIs that capture the mouse (Claude
-- Code). The Down event is swallowed so the app never sees half of a click.
config.mouse_bindings = {}
for _, mouse_reporting in ipairs({ false, true }) do
	table.insert(config.mouse_bindings, {
		event = { Up = { streak = 1, button = "Left" } },
		mods = "CTRL",
		mouse_reporting = mouse_reporting,
		action = act.OpenLinkAtMouseCursor,
	})
	table.insert(config.mouse_bindings, {
		event = { Down = { streak = 1, button = "Left" } },
		mods = "CTRL",
		mouse_reporting = mouse_reporting,
		action = NOP,
	})
end

local cheatsheet_choices = {}
for i, entry in ipairs(CHEATSHEET) do
	cheatsheet_choices[i] = { id = tostring(i), label = entry[1] }
end

local cheatsheet_selector = act.InputSelector({
	title = "Atalhos (Enter executa, Esc fecha)",
	choices = cheatsheet_choices,
	fuzzy = true,
	action = wezterm.action_callback(function(window, pane, id)
		if id then
			window:perform_action(CHEATSHEET[tonumber(id)][2], pane)
		end
	end),
})

config.keys = {
	{ key = "q", mods = "CTRL|SHIFT", action = act.CloseCurrentPane({ confirm = true }) },
	{ key = "e", mods = "CTRL|SHIFT", action = wezterm.action_callback(enter_resize) },
	{ key = "o", mods = "CTRL|SHIFT", action = wezterm.action_callback(open_selection) },
	{ key = "F2", mods = "CTRL|SHIFT", action = rename_tab },
	{ key = "F3", mods = "CTRL|SHIFT", action = pick_theme },
	{ key = "LeftArrow", mods = "ALT|SHIFT", action = place_left },
	{ key = "RightArrow", mods = "ALT|SHIFT", action = place_right },
	{ key = "UpArrow", mods = "ALT|SHIFT", action = place_above },
	{ key = "DownArrow", mods = "ALT|SHIFT", action = place_below },
	{ key = "PageUp", mods = "ALT|SHIFT", action = detach_pane },
	{ key = "PageDown", mods = "ALT|SHIFT", action = bring_pane },
	{
		key = "F1",
		-- Inside nvim, F1 belongs to nvim (its own Vim cheat sheet).
		action = wezterm.action_callback(function(window, pane)
			local proc = pane:get_foreground_process_name() or ""
			if proc:match("n?vim$") then
				window:perform_action(act.SendKey({ key = "F1" }), pane)
			else
				window:perform_action(cheatsheet_selector, pane)
			end
		end),
	},
}

-- Ctrl+Alt+arrows is taken by GNOME workspaces, so resizing gets its own mode:
-- Ctrl+Shift+E, then h/j/k/l or arrows (repeat freely), Esc/Enter to leave.
-- Ctrl+Shift+arrows switches pane without leaving it.
-- Callbacks are looked up by creation order in the main Lua state, so create
-- them on every load, in a fixed order, and only bind them during the mode.
local mode_keys = {}
local function mode_key(key, mods, run, arg)
	table.insert(mode_keys, {
		key = key,
		mods = mods,
		action = wezterm.action_callback(function(window, pane)
			if resize_state(window) then
				run(window, pane, arg)
			else
				-- Pressed before the reload that ends the mode.
				window:perform_action(act.SendKey({ key = key, mods = mods }), pane)
			end
		end),
	})
end
for _, entry in ipairs({ { "h", "Left" }, { "l", "Right" }, { "k", "Up" }, { "j", "Down" } }) do
	local letter, direction = entry[1], entry[2]
	mode_key(letter, "NONE", resize_by, { key = letter, direction = direction })
	mode_key(direction .. "Arrow", "NONE", resize_by, { key = direction .. "Arrow", direction = direction })
	mode_key(direction .. "Arrow", "CTRL|SHIFT", resize_neighbour, direction)
end
mode_key("Escape", "NONE", leave_resize)
mode_key("Enter", "NONE", leave_resize)
if wezterm.GLOBAL.resize then
	for _, binding in ipairs(mode_keys) do
		table.insert(config.keys, binding)
	end
end

-- Persist windows/tabs/panes (layout and cwd, not running processes) so the
-- next launch comes back as it was. The plugin only saves while the GUI is
-- alive, so the last state on disk is at most SAVE_INTERVAL_SECONDS old.
local SAVE_INTERVAL_SECONDS = 30

-- The earlier config-reload loop on Windows was NOT resurrect itself: it was
-- loading the vendored plugin and its state over \\wsl.localhost (a network
-- path), which stalled and retriggered reloads. With the whole config dir
-- (including vendor/) on a local Windows disk and the state dir kept local
-- too, resurrect runs fine here. Keep every path local on Windows.
local STATE_DIR
if is_windows then
	-- %LOCALAPPDATA%\wezterm-resurrect on the local disk (never the WSL share).
	local localappdata = os.getenv("LOCALAPPDATA") or (wezterm.home_dir .. "\\AppData\\Local")
	STATE_DIR = localappdata .. "\\wezterm-resurrect\\"
else
	STATE_DIR = os.getenv("WEZTERM_RESURRECT_DIR") or (wezterm.home_dir .. "/.local/state/wezterm-resurrect/")
end

-- Resurrect is Linux-only here. On Windows it caused a hard failure mode:
-- loading the plugin and running its pane-restore / gui-startup against the
-- wsl.exe shell put WezTerm into a reopen loop with intermittent freezes.
-- Layout persistence is not worth that, so skip resurrect entirely on Windows
-- and run as a plain terminal. Everything below only wires up on Linux.
local resurrect = nil
if not is_windows then
	-- wezterm.config_dir is the local config folder, so the vendored plugin is
	-- always loaded from local disk.
	package.path = package.path .. ";" .. wezterm.config_dir .. "/vendor/?.lua"
	resurrect = {
		state_manager = require("resurrect.state_manager"),
		workspace_state = require("resurrect.workspace_state"),
	}
	resurrect.state_manager.change_state_save_dir(STATE_DIR)

	-- Programs relaunched on restore (claude, opencode). Claude Code records its
	-- session id per pid in ~/.claude/sessions, so each pane resumes its own.
	local pane_tree = require("resurrect.pane_tree")
	pane_tree.resume_command = function(info)
		if not info then
			return nil
		end
		-- opencode keeps no per-pid session record; --continue picks the most
		-- recent session of the pane's directory, where the pane is restored.
		if info.name == "opencode" or (info.executable or ""):match("/opencode$") then
			return "opencode --continue"
		end
		if info.name ~= "claude" then
			return nil
		end
		local file = io.open(wezterm.home_dir .. "/.claude/sessions/" .. info.pid .. ".json", "r")
		if not file then
			return nil
		end
		local ok, session = pcall(wezterm.json_parse, file:read("*a"))
		file:close()
		if ok and session and session.sessionId then
			return "claude --resume " .. session.sessionId
		end
	end

	local function restore_pane(pane_tree_state)
		if pane_tree_state.resume then
			pane_tree_state.pane:send_text(pane_tree_state.resume .. "\r")
		else
			require("resurrect.tab_state").default_on_pane_restore(pane_tree_state)
		end
	end
	resurrect.state_manager.on_pane_restore = restore_pane

	table.insert(tick_tasks, function()
		local now = os.time()
		-- With no windows left, saving would erase the layout.
		if #wezterm.mux.all_windows() == 0 or now - (wezterm.GLOBAL.last_layout_save or 0) < SAVE_INTERVAL_SECONDS then
			return
		end
		wezterm.GLOBAL.last_layout_save = now
		resurrect.state_manager.save_state(resurrect.workspace_state.get_workspace_state())
		resurrect.state_manager.write_current_state(wezterm.mux.get_active_workspace(), "workspace")
	end)
end

-- Centered at ~89% of the screen width and ~82% of its height, leaving a
-- comfortable margin on every side. Falls back to the default size on error.
local function center_window(gui_window, scale)
	pcall(function()
		local screen = wezterm.gui.screens().active
		local width, height
		if scale then
			width = math.floor(screen.width * 0.89)
			height = math.floor(screen.height * 0.82)
			gui_window:set_inner_size(width, height)
		else
			local dims = gui_window:get_dimensions()
			width, height = dims.pixel_width, dims.pixel_height
		end
		-- Never let the window exceed the active screen (multi-monitor on
		-- Windows can report dimensions that overflow one display).
		width = math.min(width, screen.width)
		height = math.min(height, screen.height)
		local x = screen.x + (screen.width - width) // 2
		local y = screen.y + (screen.height - height) // 2
		gui_window:set_position(x, y)
	end)
end

-- Restore the saved layout; on first run (or unreadable state) open a fresh window.
-- The GNOME launcher runs `wezterm start --cwd .`, so cmd is set without args:
-- only an explicit program (`wezterm start -- prog`) skips the restore, otherwise
-- the autosave would overwrite the saved layout with the fresh window.
wezterm.on("gui-startup", function(cmd)
	local restored = not (cmd and cmd.args) and resurrect.state_manager.resurrect_on_gui_startup()
	if restored and #wezterm.mux.all_windows() > 0 then
		for _, mux_window in ipairs(wezterm.mux.all_windows()) do
			center_window(mux_window:gui_window(), false)
		end
		return
	end
	local _, _, window = wezterm.mux.spawn_window(cmd or {})
	center_window(window:gui_window(), true)
end)

return config
