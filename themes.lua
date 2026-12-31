-- Themes for the picker (Ctrl+Shift+F3). The Rafer ones follow the tokens of
-- the tema-rafer skill (rafer.css); keep them in step with it.
local wezterm = require("wezterm")

local M = {}

-- Rafer night runs from 19h to 6h.
local NIGHT_START_HOUR = 19
local NIGHT_END_HOUR = 6

-- Rafer night has no blue at all, so the blues of the 256-colour cube turn warm.
local function warm_cube()
	local levels = { 0, 95, 135, 175, 215, 255 }
	local indexed = {}
	for i = 0, 215 do
		local r, g, b = levels[i // 36 + 1], levels[i // 6 % 6 + 1], levels[i % 6 + 1]
		if b > r then
			indexed[i + 16] = string.format("#%02x%02x%02x", b, g, r)
		end
	end
	return indexed
end

local function rafer(t)
	return {
		highlight = t.warn,
		gradient = t.gradient,
		titlebar = t.bar,
		titlebar_inactive = t.bar_inactive,
		menu_bg = t.raised,
		menu_fg = t.body,
		colors = {
			foreground = t.body,
			background = t.base,
			cursor_bg = t.accent,
			cursor_border = t.accent,
			cursor_fg = t.on_accent,
			selection_bg = t.selection,
			selection_fg = t.title,
			split = t.split,
			ansi = t.ansi,
			brights = t.brights,
			indexed = t.indexed,
			tab_bar = {
				background = t.bar,
				active_tab = { bg_color = t.accent, fg_color = t.on_accent, intensity = "Bold" },
				inactive_tab = { bg_color = t.raised, fg_color = t.secondary },
				inactive_tab_hover = { bg_color = t.hover, fg_color = t.title },
				inactive_tab_edge = t.hover,
				new_tab = { bg_color = t.bar, fg_color = t.secondary },
				new_tab_hover = { bg_color = t.hover, fg_color = t.title },
			},
		},
	}
end

local function linear_gradient(colors)
	-- Oklab blending + noise avoid visible banding.
	return {
		colors = colors,
		orientation = { Linear = { angle = -45.0 } },
		interpolation = "Linear",
		blend = "Oklab",
		noise = 48,
	}
end

local BUILD = {
	["rafer-dia"] = function()
		return rafer({
			gradient = linear_gradient({ "#152523", "#16202b", "#1b1c30" }),
			base = "#16202b",
			bar = "#111b20",
			bar_inactive = "#10171c",
			raised = "#1a2a30",
			hover = "#25403f",
			split = "#4d7a70",
			title = "#e8f2ee",
			body = "#c9d7d2",
			secondary = "#8fa3a0",
			accent = "#8fdcc6",
			on_accent = "#0c1f1a",
			warn = "#f5c451",
			selection = "#2f5a52",
			ansi = { "#24343a", "#ff7a6b", "#8cd9a8", "#f5c451", "#8fb4f5", "#d3a9e0", "#8fdcc6", "#c9d7d2" },
			brights = { "#6e8584", "#ffb0a5", "#b4edc8", "#ffdc8a", "#b5cefa", "#e6c8f0", "#b2e8d8", "#e8f2ee" },
		})
	end,
	["rafer-noite"] = function()
		return rafer({
			gradient = {
				colors = { "#3d2a15", "#2a1e17", "#1c1514" },
				orientation = { Radial = { cx = 0.15, cy = 0.08, radius = 1.25 } },
				interpolation = "Linear",
				blend = "Oklab",
				noise = 48,
			},
			base = "#2a1e17",
			bar = "#1a1310",
			bar_inactive = "#16100d",
			raised = "#30231a",
			hover = "#4a3722",
			split = "#80653f",
			title = "#f2e6d0",
			body = "#dccdb5",
			secondary = "#a8957a",
			accent = "#b2d98a",
			on_accent = "#142008",
			warn = "#f7b13c",
			selection = "#5c4a22",
			-- The blue slot is copper and the cyan one is light green.
			ansi = { "#3f3025", "#ff6e55", "#a6d877", "#f7b13c", "#e8a87c", "#d9a8cc", "#c4e49e", "#dccdb5" },
			brights = { "#8e7e68", "#ffc2b4", "#cde8a6", "#ffd27a", "#f4c6a4", "#ecc9e2", "#dcf0c2", "#f2e6d0" },
			indexed = warm_cube(),
		})
	end,
	["rose-pine"] = function()
		-- rose-pine-moon with a lavender-tinted foreground and a warm cursor.
		-- Loading every built-in scheme is slow, so keep the one used.
		if not wezterm.GLOBAL.base_scheme then
			wezterm.GLOBAL.base_scheme = wezterm.json_encode(wezterm.color.get_builtin_schemes()["rose-pine-moon"])
		end
		local scheme = wezterm.json_parse(wezterm.GLOBAL.base_scheme)
		scheme.foreground = "#cbb8ff"
		scheme.cursor_bg = "#f6c177"
		scheme.cursor_border = "#f6c177"
		scheme.cursor_fg = "#232136"
		scheme.selection_bg = "#4a4570"
		scheme.selection_fg = "#ffffff"
		scheme.split = "#c4a7e7"
		scheme.tab_bar = {
			background = "#231f3d",
			active_tab = { bg_color = "#c4a7e7", fg_color = "#232136", intensity = "Bold" },
			inactive_tab = { bg_color = "#2b2347", fg_color = "#908caa" },
			inactive_tab_hover = { bg_color = "#393552", fg_color = "#cbb8ff", italic = true },
			new_tab = { bg_color = "#231f3d", fg_color = "#908caa" },
			new_tab_hover = { bg_color = "#393552", fg_color = "#cbb8ff" },
		}
		return {
			highlight = "#f6c177",
			gradient = linear_gradient({ "#0F0A1C", "#1E1135", "#3B2261" }),
			titlebar = "#231f3d",
			titlebar_inactive = "#1c1a30",
			menu_bg = "#2b2347",
			menu_fg = "#cbb8ff",
			colors = scheme,
		}
	end,
}

M.AUTO = "auto"
M.CHOICES = {
	{ id = M.AUTO, label = "Rafer automático   Dia, e Noite das 19h às 6h" },
	{ id = "rafer-dia", label = "Rafer Dia          Fundo do mar" },
	{ id = "rafer-noite", label = "Rafer Noite        Vela, sem azul" },
	{ id = "rose-pine", label = "Rosé Pine          roxo, o anterior" },
}

-- The choice lives outside the config dir, which is a git repo.
local function choice_path()
	if wezterm.target_triple:find("windows") then
		return (os.getenv("LOCALAPPDATA") or (wezterm.home_dir .. "\\AppData\\Local")) .. "\\wezterm-theme"
	end
	return os.getenv("WEZTERM_THEME_FILE") or (wezterm.home_dir .. "/.local/state/wezterm-theme")
end

function M.choice()
	local file = io.open(choice_path(), "r")
	local id = file and file:read("l")
	if file then
		file:close()
	end
	return BUILD[id] and id or M.AUTO
end

function M.choose(id)
	local file, err = io.open(choice_path(), "w")
	if not file then
		return nil, err
	end
	file:write(id, "\n")
	file:close()
	return true
end

-- Name of the theme to show right now.
function M.current()
	local id = M.choice()
	if id ~= M.AUTO then
		return id
	end
	local hour = tonumber(os.date("%H"))
	return (hour >= NIGHT_START_HOUR or hour < NIGHT_END_HOUR) and "rafer-noite" or "rafer-dia"
end

function M.build(name)
	return BUILD[name]()
end

return M
