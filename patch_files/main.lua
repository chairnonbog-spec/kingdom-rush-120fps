local dok, deval = pcall(require, "debug_eval")

if not dok or not deval then
	require("main_globals")
end

KR_OS = love.system.getOS()

if KR_TARGET == "universal" then
	if KR_PLATFORM == "ios" then
		local ffi = require("ffi")

		ffi.cdef(" size_t kr_get_device_model(char* buf, size_t bufSize); ")

		local buf_max_size = 1024
		local buffer = ffi.new("char[?]", buf_max_size)
		local buffer_length = ffi.C.kr_get_device_model(buffer, buf_max_size)
		local device_model = ffi.string(buffer, buffer_length)
		local m = {
			string.match(device_model, "(%a+)(%d+),")
		}

		if m[1] == "iPad" then
			KR_TARGET = "tablet"
		else
			KR_TARGET = "phone"
		end

		print("UNIVERSAL TARGET SOLVED:", KR_TARGET)
	else
		print("ERROR: KR_TARGET==universal and not solved in this platform")

		return
	end
end

local base_dir = love.filesystem.getSourceBaseDirectory()
local work_dir = love.filesystem.getWorkingDirectory()
local ppref = nil

if love.filesystem.isFused() then
	ppref = ""
elseif KR_PLATFORM == "xbox" or KR_PLATFORM == "uwp" then
	ppref = ""
elseif KR_PLATFORM == "android" then
	ppref = base_dir .. "/lovegame/"
elseif base_dir ~= work_dir then
	ppref = ""
else
	ppref = "src/"
end

local apref = ppref .. "_assets/"
local rel_ppref = ""
local rel_apref = "_assets/"
local jpref = "joint_apk"

if love.filesystem.isFused() and KR_PLATFORM == "android" and love.filesystem.isDirectory(jpref) then
	local ffi = require("ffi")
	local arch = ffi.abi("gc64") and "64" or "32"
	ppref = jpref .. "/gc" .. arch .. "/"
	apref = jpref .. "/"
	rel_ppref = ppref
	rel_apref = apref

	print(string.format("main.lua - joint_apk found: configuring ppref:%s apref:%s", ppref, apref))
end

local additional_paths = {
	string.format("%s?.lua", ppref),
	string.format("%s%s-%s/?.lua", ppref, KR_GAME, KR_TARGET),
	string.format("%s%s/?.lua", ppref, KR_GAME),
	string.format("%sall-%s/?.lua", ppref, KR_TARGET),
	string.format("%sall/?.lua", ppref),
	string.format("%slib/?.lua", ppref),
	string.format("%slib/?/init.lua", ppref),
	string.format("%s%s-%s/?.lua", apref, KR_GAME, KR_TARGET),
	string.format("%sall-%s/?.lua", apref, KR_TARGET)
}
package.path = package.path .. ";" .. table.concat(additional_paths, ";")

love.filesystem.setRequirePath("?.lua;?/init.lua" .. ";" .. table.concat(additional_paths, ";"))

KR_FULLPATH_BASE = base_dir .. "/src"
KR_PATH_ROOT = string.format("%s", rel_ppref)
KR_PATH_ALL = string.format("%s%s", rel_ppref, "all")
KR_PATH_ALL_TARGET = string.format("%s%s-%s", rel_ppref, "all", KR_TARGET)
KR_PATH_GAME = string.format("%s%s", rel_ppref, KR_GAME)
KR_PATH_GAME_TARGET = string.format("%s%s-%s", rel_ppref, KR_GAME, KR_TARGET)
KR_PATH_ASSETS_ROOT = string.format("%s", rel_apref)
KR_PATH_ASSETS_ALL_TARGET = string.format("%s%s-%s", rel_apref, "all", KR_TARGET)
KR_PATH_ASSETS_GAME_TARGET = string.format("%s%s-%s", rel_apref, KR_GAME, KR_TARGET)

if KR_TARGET == "tablet" then
	KR_PATH_ASSETS_ALL_FALLBACK = {
		{
			path = string.format("%s%s-%s", rel_apref, "all", "tablet")
		},
		{
			path = string.format("%s%s-%s", rel_apref, "all", "phone")
		}
	}
	KR_PATH_ASSETS_GAME_FALLBACK = {
		{
			texture_size = "ipadhd",
			path = string.format("%s%s-%s", rel_apref, KR_GAME, "tablet")
		},
		{
			texture_size = "iphonehd",
			path = string.format("%s%s-%s", rel_apref, KR_GAME, "phone")
		}
	}
end

local log = require("klua.log")

require("klua.table")
require("klua.dump")
require("version")
require("constants")

if version.build == "RELEASE" then
	DEBUG = nil
	log.level = log.ERROR_LEVEL
	local ok, l = pcall(require, "log_levels_release")
	log.default_level_by_name = ok and l or {}
else
	DEBUG = true
	log.level = log.INFO_LEVEL
	local ok, l = pcall(require, "log_levels_debug")
	log.default_level_by_name = ok and l or {}
end

if KR_PLATFORM == "android" then
	function log.print_fn(s)
		print(s)
	end
elseif (KR_PLATFORM == "xbox" or KR_PLATFORM == "uwp") and KR_OS == "UWP" or KR_OS == "GDK Xbox" or KR_OS == "GDK Desktop" then
	local ffi = require("ffi")

	ffi.cdef("void SDL_Log(const char* fmt, ...);")

	local lib = ffi.load("SDL2.dll")

	if lib then
		function log.print_fn(s)
			lib.SDL_Log(s)
		end
	end
end

local features = require("features")
local storage = require("storage")
local F = require("klove.font_db")
local MU = require("main_utils")
local i18n = require("i18n")
main = {
	handler = nil,
	profiler = nil,
	profiler_displayed = false,
	draw_stats = nil,
	draw_stats_displayed = false,
	log_output = nil,
	set_locale = function (self, locale)
		i18n.load_locale(locale)

		if DEBUG then
			package.loaded["data.font_subst"] = nil
		end

		local fs = require("data.font_subst")

		for _, v in pairs(fs.global) do
			F:set_font_subst(unpack(v))
		end

		local locale_subst = fs[locale] or fs.default

		for _, v in pairs(locale_subst) do
			F:set_font_subst(unpack(v))
		end
	end
}

local function close_log()
	if main.log_output then
		log.error("<< closing >>")
		io.stderr:write("Closing log file\n")
		io.flush()
		main.log_output:close()
		io.stderr:write("Bye\n")
	end
end

-- ===== kr120fps patch additions: timer, stats, smooth icons, countdowns, time-stop, advanced settings =====
local kr_bit = require("bit")
local kr_V = require("klua.vector")
local kr_v = kr_V.v
local G = love.graphics

local kr_state = {
	gui = nil,
	patch_hooked = false,
	stats_hooked = false,
	anim_time = 0,
	settlement_t0 = nil,
	adv = {
		open = false,
		tab = 1,
		capturing = nil
	}
}

local KR_CFG_FILE = "kr120fps_config.lua"
local KR_CFG_DEFAULTS = {
	fast_rate = 2.0,
	slow_rate = 0.5,
	timer_enabled = true,
	countdown_enabled = true,
	stats_enabled = true,
	keys = {
		toggle_fast = "t",
		toggle_slow = "y",
		toggle_timer = "u",
		hide_ui = "f8",
		command = "space",
		pause = "escape",
		wave_enter = "return",
		pow_1 = "1",
		pow_2 = "2",
		pow_3 = "3",
		hero_1 = "4",
		hero_2 = "5",
		hero_3 = "6",
		wave = "w",
		bag = "q",
		item_coins = "f1",
		item_hearts = "f2",
		item_freeze = "f3",
		item_dynamite = "f4",
		item_atomic_freeze = "f5",
		item_atomic_bomb = "f6"
	}
}

local kr_cfg = nil

local function kr_clamp(v, lo, hi)
	if v < lo then
		return lo
	elseif v > hi then
		return hi
	end

	return v
end

local function kr_deepcopy(t)
	if type(t) ~= "table" then
		return t
	end

	local out = {}

	for k, v in pairs(t) do
		out[k] = kr_deepcopy(v)
	end

	return out
end

local function kr_serialize_value(v)
	local tv = type(v)

	if tv == "string" then
		return string.format("%q", v)
	elseif tv == "number" then
		return tostring(v)
	elseif tv == "boolean" then
		return tostring(v)
	elseif tv == "table" then
		local parts = {}

		for k, val in pairs(v) do
			local ks = type(k) == "string" and string.format("[%q]", k) or ("[" .. tostring(k) .. "]")

			parts[#parts + 1] = ks .. "=" .. kr_serialize_value(val)
		end

		return "{" .. table.concat(parts, ",") .. "}"
	end

	return "nil"
end

local function kr_locale_is_zh()
	local loc = (i18n and i18n.current_locale) or (main and main.params and main.params.locale) or "zh-Hans"

	return type(loc) == "string" and loc:sub(1, 2) == "zh"
end

local function kr_t(cn, en)
	return kr_locale_is_zh() and cn or en
end

local function kr_cfg_sanitize(out, src)
	if type(src) ~= "table" then
		return out
	end

	if type(src.fast_rate) == "number" then
		out.fast_rate = kr_clamp(src.fast_rate, 1.1, 10.0)
	end

	if type(src.slow_rate) == "number" then
		out.slow_rate = kr_clamp(src.slow_rate, 0.1, 0.95)
	end

	for _, k in ipairs({ "timer_enabled", "countdown_enabled", "stats_enabled" }) do
		if type(src[k]) == "boolean" then
			out[k] = src[k]
		end
	end

	if type(src.keys) == "table" then
		for k in pairs(out.keys) do
			local v = src.keys[k]

			if type(v) == "string" and #v > 0 then
				out.keys[k] = v
			end
		end
	end

	return out
end

local function kr_ensure_config()
	if kr_cfg then
		return kr_cfg
	end

	kr_cfg = kr_deepcopy(KR_CFG_DEFAULTS)

	local ok, content = pcall(love.filesystem.read, KR_CFG_FILE)

	if ok and type(content) == "string" and #content > 0 then
		local chunk = loadstring(content)

		if chunk then
			setfenv(chunk, {})

			local ok2, data = pcall(chunk)

			if ok2 and type(data) == "table" then
				kr_cfg_sanitize(kr_cfg, data)
			end
		end
	end

	return kr_cfg
end

local function kr_save_config()
	kr_ensure_config()

	local ok, err = pcall(love.filesystem.write, KR_CFG_FILE, "return " .. kr_serialize_value(kr_cfg) .. "\n")

	if not ok then
		log.error("kr120fps: failed to save config: %s", tostring(err))
	end
end

local function kr_sync_storage_keys()
	local ok, storage_mod = pcall(require, "storage")

	if not ok or type(storage_mod) ~= "table" then
		return
	end

	local ok2, settings = pcall(function ()
		return storage_mod:load_settings()
	end)

	if not ok2 or type(settings) ~= "table" then
		return
	end

	local k = kr_cfg.keys

	settings.key_pow_1 = k.pow_1
	settings.key_pow_2 = k.pow_2
	settings.key_pow_3 = k.pow_3
	settings.key_hero_1 = k.hero_1
	settings.key_hero_2 = k.hero_2
	settings.key_hero_3 = k.hero_3
	settings.key_wave = k.wave
	settings.key_item_coins = k.item_coins
	settings.key_item_hearts = k.item_hearts
	settings.key_item_freeze = k.item_freeze
	settings.key_item_dynamite = k.item_dynamite
	settings.key_item_atomic_freeze = k.item_atomic_freeze
	settings.key_item_atomic_bomb = k.item_atomic_bomb

	pcall(function ()
		storage_mod:save_settings(settings)
	end)
end

local function kr_play_click()
	pcall(function ()
		local S = require("sound_db")

		if S and S.queue then
			S:queue("GUIButtonCommon")
		end
	end)
end

local function kr_active_gui()
	local g = rawget(_G, "game")

	if g and g.game_gui and g.game_gui.game and g.game_gui.window then
		return g.game_gui
	end

	local gui = kr_state.gui

	if gui and gui.game and gui.window then
		return gui
	end

	return nil
end

-- ---------- fonts & custom views ----------
local kr_font_cache = {}

local function kr_font(name, size)
	local key = tostring(name) .. ":" .. tostring(size)
	local f = kr_font_cache[key]

	if not f then
		f = F:f(name, size)
		kr_font_cache[key] = f
	end

	return f
end

local kr_text_overlay_cls = nil

local function kr_text_overlay_class()
	if kr_text_overlay_cls then
		return kr_text_overlay_cls
	end

	local class = require("middleclass")
	local C = class("KrTextOverlay", KView)

	function C:initialize(w, h)
		KView.initialize(self)

		self.size = kr_v(w or 10, h or 10)
		self.text = ""
		self.font_name = "hud"
		self.font_size = 20
		self.color = {
			255,
			240,
			190,
			255
		}
		self.outline_color = nil
		self.outline_width = 2
		self.bg_color = nil
		self.border_color = nil
		self.border_width = 2
		self.radius = 8
		self.text_offset_y = 0
		self.text_align = "center"
		self.pad_x = 10
		self.propagate_on_click = true
		self.propagate_on_down = true
		self.propagate_on_up = true
		self.propagate_on_enter = true
		self.propagate_on_exit = true
	end

	function C:_draw_self()
		local txt = self.text

		if not txt or txt == "" then
			return
		end

		local gr = love.graphics
		local cr, cg, cb, ca = gr.getColor()
		local old_font = gr.getFont()

		if self.bg_color then
			local bg = self.bg_color

			gr.setColor(bg[1], bg[2], bg[3], bg[4] or 255)
			gr.rectangle("fill", 0, 0, self.size.x, self.size.y, self.radius, self.radius, 6)

			if self.border_color then
				local bc = self.border_color

				gr.setColor(bc[1], bc[2], bc[3], bc[4] or 255)
				gr.setLineWidth(self.border_width or 2)
				gr.rectangle("line", 1, 1, self.size.x - 2, self.size.y - 2, self.radius, self.radius, 6)
				gr.setLineWidth(1)
			end
		end

		local f = kr_font(self.font_name, self.font_size)

		gr.setFont(f)

		local tw = f:getWidth(txt)
		local th = f:getHeight()
		local x = (self.size.x - tw) * 0.5

		if self.text_align == "left" then
			x = self.pad_x or 10
		end

		local y = (self.size.y - th) * 0.5 + (self.text_offset_y or 0)
		local oc = self.outline_color

		if oc then
			local ow = self.outline_width or 2

			gr.setColor(oc[1], oc[2], oc[3], oc[4] or 255)
			gr.print(txt, x - ow, y)
			gr.print(txt, x + ow, y)
			gr.print(txt, x, y - ow)
			gr.print(txt, x, y + ow)
			gr.print(txt, x - ow, y - ow)
			gr.print(txt, x + ow, y - ow)
			gr.print(txt, x - ow, y + ow)
			gr.print(txt, x + ow, y + ow)
		end

		local tc = self.color

		gr.setColor(tc[1], tc[2], tc[3], tc[4] or 255)
		gr.print(txt, x, y)
		gr.setColor(cr, cg, cb, ca)

		if old_font then
			gr.setFont(old_font)
		end
	end

	kr_text_overlay_cls = C

	return C
end

-- ---------- smooth speed / time-stop icons ----------
local kr_speed_widths = {
	1, 2, 3, 4, 5, 6, 6, 6, 5, 4, 3, 2, 1
}
local kr_speed_palette_normal = {
	{ 255, 255, 255 }, { 255, 255, 255 }, { 255, 255, 255 }, { 255, 255, 255 }, { 255, 255, 255 },
	{ 236, 229, 190 },
	{ 232, 223, 176 }, { 232, 223, 176 }, { 232, 223, 176 }, { 232, 223, 176 },
	{ 213, 205, 161 }, { 188, 181, 142 }, { 182, 175, 138 }
}
local kr_speed_palette_gold = {
	{ 255, 249, 196 }, { 255, 249, 196 }, { 255, 249, 196 }, { 254, 246, 184 }, { 251, 205, 24 },
	{ 251, 203, 13 }, { 251, 203, 13 }, { 251, 203, 13 }, { 251, 203, 13 },
	{ 245, 193, 11 }, { 222, 150, 6 }, { 209, 126, 3 }, { 209, 126, 3 }
}

local kr_icon_imgs = nil

local function kr_point_in_tri(px, py, ax, ay, bx, by, cx, cy)
	local d1 = (px - bx) * (ay - by) - (ax - bx) * (py - by)
	local d2 = (px - cx) * (by - cy) - (bx - cx) * (py - cy)
	local d3 = (px - ax) * (cy - ay) - (cx - ax) * (py - ay)
	local has_neg = d1 < 0 or d2 < 0 or d3 < 0
	local has_pos = d1 > 0 or d2 > 0 or d3 > 0

	return not (has_neg and has_pos)
end

local function kr_palette_at(pal, gy)
	local t = gy - 0.5

	if t <= 1 then
		local c = pal[1]

		return c[1], c[2], c[3]
	elseif t >= 13 then
		local c = pal[13]

		return c[1], c[2], c[3]
	end

	local i = math.floor(t)
	local f = t - i
	local c1 = pal[i]
	local c2 = pal[i + 1] or c1

	return c1[1] + (c2[1] - c1[1]) * f, c1[2] + (c2[2] - c1[2]) * f, c1[3] + (c2[3] - c1[3]) * f
end

local function kr_build_icon(kind, pal)
	local N = 90
	local cell = N / 15
	local SS = 4
	local inv_ss = 1 / SS
	local data = love.image.newImageData(N, N)
	local is_stop = kind == "stop"

	for y = 0, N - 1 do
		for x = 0, N - 1 do
			local cnt = 0
			local rs, gs, bs = 0, 0, 0

			for sy = 0, SS - 1 do
				local gy = (y + (sy + 0.5) * inv_ss) / cell

				for sx = 0, SS - 1 do
					local gx = (x + (sx + 0.5) * inv_ss) / cell
					local inside

					if is_stop then
						inside = kr_point_in_tri(gx, gy, 1.5, 1, 13.5, 1, 7.5, 7.5) or kr_point_in_tri(gx, gy, 1.5, 14, 13.5, 14, 7.5, 7.5)
					else
						inside = kr_point_in_tri(gx, gy, 1, 1, 7, 7.5, 1, 14) or kr_point_in_tri(gx, gy, 8, 1, 14, 7.5, 8, 14)
					end

					if inside then
						local r, g, b = kr_palette_at(pal, gy)

						rs = rs + r
						gs = gs + g
						bs = bs + b
						cnt = cnt + 1
					end
				end
			end

			if cnt > 0 then
				local total = SS * SS

				data:setPixel(x, y, math.floor(rs / cnt + 0.5), math.floor(gs / cnt + 0.5), math.floor(bs / cnt + 0.5), math.floor(255 * cnt / total + 0.5))
			else
				data:setPixel(x, y, 0, 0, 0, 0)
			end
		end
	end

	local img = G.newImage(data)

	img:setFilter("linear", "linear")

	return img
end

local function kr_icon_images()
	if kr_icon_imgs then
		return kr_icon_imgs
	end

	local imgs = {}
	local kinds = { "fast", "stop" }
	local pals = {
		normal = kr_speed_palette_normal,
		gold = kr_speed_palette_gold
	}

	for _, kind in ipairs(kinds) do
		for pname, pal in pairs(pals) do
			local oki, img = pcall(kr_build_icon, kind, pal)

			if oki then
				imgs[kind .. "_" .. pname] = img
			end
		end
	end

	kr_icon_imgs = imgs

	return imgs
end

local kr_speed_overlay_cls = nil

local function kr_speed_overlay_class()
	if kr_speed_overlay_cls then
		return kr_speed_overlay_cls
	end

	local class = require("middleclass")
	local C = class("KrSpeedIconOverlay", KView)

	function C:initialize(button, kind)
		KView.initialize(self)

		self.button = button
		self.kind = kind or "fast"
		self.size = button.size
		self.propagate_on_click = true
		self.propagate_on_down = true
		self.propagate_on_up = true
		self.propagate_on_enter = true
		self.propagate_on_touch_down = true
		self.propagate_on_touch_up = true
		self.propagate_on_touch_move = true
	end

	function C:_draw_self()
		local b = self.button
		local ss = b and b.image_ss

		if not ss then
			return
		end

		local rs = ss.ref_scale or 1
		local trim = ss.trim
		local quad = ss.f_quad
		local fx, fy = quad[3], quad[4]
		local vx, vy = trim[1] * rs, trim[2] * rs
		local is_hd = fx >= 48
		local mx0, my0, mx1, my1, mr, mg, mb, radius

		if is_hd then
			mx0, my0, mx1, my1 = 16, 13, 38, 37
			mr, mg, mb = 27, 21, 16
			radius = 2 * rs
		else
			mx0, my0, mx1, my1 = 11, 9, 29, 27
			mr, mg, mb = 35, 28, 23
			radius = 0
		end

		local x0 = vx + mx0 * rs
		local y0 = vy + my0 * rs
		local w = (mx1 - mx0) * rs
		local h = (my1 - my0) * rs
		local cr, cg, cb, ca = G.getColor()

		G.setColor(mr, mg, mb, ca)

		if radius > 0 then
			G.rectangle("fill", x0, y0, w, h, radius, radius, 4)
		else
			G.rectangle("fill", x0, y0, w, h)
		end

		local gold = b.image_name == "pause_btn_0002"
		local cell = math.min(w / 15, h / 15)
		local ox = x0 + (w - 15 * cell) * 0.5
		local oy = y0 + (h - 15 * cell) * 0.5
		local imgs = kr_icon_images()
		local img = imgs and imgs[self.kind .. (gold and "_gold" or "_normal")]

		if img then
			G.setColor(255, 255, 255, ca)

			local sc = (15 * cell) / 90

			G.draw(img, ox, oy, 0, sc, sc)
		else
			local pal = gold and kr_speed_palette_gold or kr_speed_palette_normal

			if self.kind == "stop" then
				-- hourglass fallback: two triangles drawn as thin rows
				for r = 1, 13 do
					local col = pal[r]
					local ww = kr_speed_widths[r] * cell

					G.setColor(col[1], col[2], col[3], ca)
					G.rectangle("fill", ox + (7.5 - ww / 2) * cell, oy + r * cell, ww * cell, cell)
					G.setColor(col[1], col[2], col[3], ca)
					G.rectangle("fill", ox + (7.5 - ww / 2) * cell, oy + (14 - r) * cell, ww * cell, cell)
				end
			else
				for r = 1, 13 do
					local col = pal[r]

					G.setColor(col[1], col[2], col[3], ca)

					local ww = kr_speed_widths[r] * cell
					local yy = oy + r * cell

					G.rectangle("fill", ox + cell, yy, ww, cell)
					G.rectangle("fill", ox + 8 * cell, yy, ww, cell)
				end
			end
		end

		G.setColor(cr, cg, cb, ca)
	end

	kr_speed_overlay_cls = C

	return C
end

-- ---------- speed / time-stop state ----------
local function kr_apply_speed_value(gui)
	if not gui or not gui.game then
		return
	end

	local store = gui.game.store
	local mode = store.kr_speed_mode or "normal"

	if mode == "fast" then
		store.speed_mult = kr_cfg.fast_rate
	elseif mode == "slow" then
		store.speed_mult = kr_cfg.slow_rate
	else
		store.speed_mult = 1
	end
end

local function kr_refresh_speed_buttons(gui)
	if not gui or not gui.kr_speed_btn then
		return
	end

	local store = gui.game and gui.game.store
	local mode = store and store.kr_speed_mode or "normal"

	local function set_state(btn, active)
		if not btn then
			return
		end

		if active then
			btn.default_image_name = "pause_btn_0002"
			btn:set_image("pause_btn_0002")
		else
			btn.default_image_name = "pause_btn_0001"
			btn:set_image("pause_btn_0001")
		end

		btn.hover_image_name = "pause_btn_0002"
		btn.click_image_name = "pause_btn_0002"
	end

	set_state(gui.kr_speed_btn, mode == "fast")
	set_state(gui.kr_stop_btn, mode == "slow")
end

local function kr_set_speed_mode(gui, mode)
	if not gui or not gui.game then
		return
	end

	gui.game.store.kr_speed_mode = mode
	kr_apply_speed_value(gui)
	kr_refresh_speed_buttons(gui)
end

local function kr_toggle_speed_mode(gui, which)
	if not gui or not gui.game then
		return
	end

	local cur = gui.game.store.kr_speed_mode or "normal"

	kr_play_click()

	if which == "fast" then
		kr_set_speed_mode(gui, cur == "fast" and "normal" or "fast")
	else
		kr_set_speed_mode(gui, cur == "slow" and "normal" or "slow")
	end
end

local function kr_attach_buttons(gui)
	local pause = gui and gui.hud_pause

	if not pause or not gui.game then
		return
	end

	local store = gui.game.store
	local sx = pause.scale and pause.scale.x or 1

	if sx == 0 then
		sx = 1
	end

	local function make_button(kind, offset)
		local bracket = KImageView:new("pause_base")

		bracket.pos = kr_v(offset / sx, 0)

		local button = KImageButton:new("pause_btn_0001", "pause_btn_0002", "pause_btn_0002")

		button.anchor = kr_v(button.size.x / 2, 0)
		button.pos = kr_v(bracket.size.x / 2, 25)
		bracket:add_child(button)

		local Overlay = kr_speed_overlay_class()
		local overlay = Overlay:new(button, kind)

		overlay.pos = kr_v(0, 0)
		button:add_child(overlay)
		pause:add_child(bracket)

		return bracket, button
	end

	local stop_bracket, stop_btn = make_button("stop", -128)
	local speed_bracket, speed_btn = make_button("fast", -64)

	function speed_btn.on_click()
		kr_toggle_speed_mode(gui, "fast")
	end

	function stop_btn.on_click()
		kr_toggle_speed_mode(gui, "slow")
	end

	store.kr_speed_mode = "normal"
	store.speed_mult = 1
	gui.hud_stop = stop_bracket
	gui.kr_stop_btn = stop_btn
	gui.hud_speed = speed_bracket
	gui.kr_speed_btn = speed_btn
	pcall(kr_icon_images)
	kr_refresh_speed_buttons(gui)
end

-- ---------- level timer ----------
local kr_timer_view_cls = nil

local function kr_timer_view_class()
	if kr_timer_view_cls then
		return kr_timer_view_cls
	end

	local class = require("middleclass")
	local C = class("KrTimerView", KView)

	function C:initialize(w, h)
		KView.initialize(self)

		self.size = kr_v(w or 80, h or 28)
		self.text = ""
		self.font_name = "hud"
		self.font_size = 11
		self.color = {
			255,
			242,
			196,
			255
		}
		self.outline_color = {
			22,
			16,
			10,
			255
		}
	end

	function C:_draw_self()
		local txt = self.text

		if not txt or txt == "" then
			return
		end

		local gr = love.graphics
		local cr, cg, cb, ca = gr.getColor()
		local old_font = gr.getFont()
		local w, h = self.size.x, self.size.y
		local r = math.max(2, math.min(6, h * 0.24))
		local a = ca or 255

		-- beveled game-button face (matches pause_btn styling)
		gr.setColor(96, 88, 76, a)
		gr.rectangle("fill", 0, 0, w, h, r, r, 6)
		gr.setColor(52, 46, 38, a)
		gr.rectangle("fill", 1, 1, w - 2, h - 2, math.max(1, r - 1), math.max(1, r - 1), 6)
		gr.setColor(23, 18, 14, a)
		gr.rectangle("fill", 2.2, 2.2, w - 4.4, h - 4.4, math.max(1, r - 1.5), math.max(1, r - 1.5), 6)
		gr.setColor(40, 32, 24, a)
		gr.rectangle("fill", 3.2, 3.2, w - 6.4, h - 6.4, math.max(1, r - 2), math.max(1, r - 2), 6)
		gr.setColor(26, 20, 14, a)
		gr.rectangle("fill", 4.2, 4.8, w - 8.4, h - 8.8, math.max(1, r - 2), math.max(1, r - 2), 6)
		gr.setColor(150, 132, 104, math.floor(a * 0.45))
		gr.rectangle("fill", 6, 3.2, w - 12, 1.2, 1, 1, 4)

		local f = kr_font(self.font_name, self.font_size)

		gr.setFont(f)

		local tw = f:getWidth(txt)
		local th = f:getHeight()
		local x = (w - tw) * 0.5
		local y = (h - th) * 0.5
		local oc = self.outline_color

		if oc then
			gr.setColor(oc[1], oc[2], oc[3], a)
			gr.print(txt, x - 1.2, y)
			gr.print(txt, x + 1.2, y)
			gr.print(txt, x, y - 1.2)
			gr.print(txt, x, y + 1.2)
		end

		local tc = self.color

		gr.setColor(tc[1], tc[2], tc[3], a)
		gr.print(txt, x, y)
		gr.setColor(cr, cg, cb, ca)

		if old_font then
			gr.setFont(old_font)
		end
	end

	kr_timer_view_cls = C

	return C
end

local function kr_attach_timer(gui)
	local hud = gui and gui.hud_counters

	if not hud then
		return
	end

	-- reuse the original pause_base frame + button face language used by the speed buttons
	local frame = KImageView:new("pause_base")
	local fsx, fsy = 2.0, 0.9
	local fpos_x, fpos_y = 338, 10

	frame.pos = kr_v(fpos_x, fpos_y)
	frame.scale = kr_v(fsx, fsy)
	hud:add_child(frame)

	local face_x = fpos_x + (frame.size.x * 0.5 - 21.33) * fsx
	local face_y = fpos_y + 25 * fsy
	local face_w = 42.66 * fsx
	local face_h = 38.4 * fsy
	local View = kr_timer_view_class()
	local timer = View:new(face_w, face_h)

	timer.pos = kr_v(face_x, face_y)
	timer.text = ""
	hud:add_child(timer)
	gui.kr_timer_frame = frame
	gui.kr_timer_label = timer
end

local function kr_format_time(sec)
	sec = math.max(0, math.floor((sec or 0) + 0.0001))

	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60

	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end

	return string.format("%02d:%02d", m, s)
end

local function kr_gui_update(gui, dt)
	local store = gui.game and gui.game.store
	local lbl = gui.kr_timer_label

	if lbl then
		local enabled = kr_cfg.timer_enabled and store ~= nil

		if gui.kr_timer_frame then
			gui.kr_timer_frame.hidden = not enabled
		end

		lbl.hidden = not enabled

		if enabled then
			local text = (kr_locale_is_zh() and "时间 " or "Time ") .. kr_format_time(store.tick_ts or 0)

			if lbl.text ~= text then
				lbl.text = text
			end
		elseif lbl.text ~= "" then
			lbl.text = ""
		end
	end
end

-- ---------- ability / hero countdowns ----------
local function kr_cd_label_for(owner, font_size, offset_y)
	if owner.kr_cd_label then
		return owner.kr_cd_label
	end

	local C = kr_text_overlay_class()
	local lbl = C:new(owner.size.x, owner.size.y)

	lbl.font_name = "hud"
	lbl.font_size = font_size
	lbl.color = {
		255,
		246,
		196,
		255
	}
	lbl.outline_color = {
		24,
		17,
		10,
		255
	}
	lbl.outline_width = 3
	lbl.text_offset_y = offset_y or 0
	lbl.text = ""
	lbl.propagate_on_click = true
	owner:add_child(lbl)
	owner.kr_cd_label = lbl

	return lbl
end

local function kr_update_power_countdown(btn)
	if not kr_cfg then
		return
	end

	local lbl = btn.kr_cd_label

	if not kr_cfg.countdown_enabled then
		if lbl then
			lbl.text = ""
		end

		return
	end

	local text = ""

	if btn.mode == "cooldown" and btn.cooldown_view and btn.cooldown_view.start_ts and btn.cooldown_time then
		local gui = kr_active_gui()
		local store = gui and gui.game and gui.game.store

		if store and store.ts then
			local remain = btn.cooldown_time - (store.ts - btn.cooldown_view.start_ts)

			if remain > 0.05 then
				text = tostring(math.ceil(remain))
			end
		end
	end

	if text ~= "" then
		lbl = lbl or kr_cd_label_for(btn, 18, 0)
		lbl.text = text
	elseif lbl then
		lbl.text = ""
	end
end

local function kr_update_hero_countdown(portrait)
	if not kr_cfg then
		return
	end

	local lbl = portrait.kr_cd_label

	if not kr_cfg.countdown_enabled then
		if lbl then
			lbl.text = ""
		end

		return
	end

	local text = ""
	local gui = kr_active_gui()
	local e = nil

	if gui and gui.entity_by_id and portrait.hero_id then
		e = gui:entity_by_id(portrait.hero_id)
	end

	if not e and force_hero then
		e = force_hero
	end

	if e and e.health and e.health.dead and portrait.death_start_ts then
		local store = gui and gui.game and gui.game.store
		local ts = store and store.ts or 0
		local lifetime = e.health.dead_lifetime or 10
		local remain = lifetime - (ts - portrait.death_start_ts)

		if remain > 0.05 then
			text = tostring(math.ceil(remain))
		end
	end

	if text ~= "" then
		lbl = lbl or kr_cd_label_for(portrait, 24, -3)
		lbl.text = text
	elseif lbl then
		lbl.text = ""
	end
end

-- ---------- battle stats ----------
local function kr_is_holder_type(t)
	if not t then
		return true
	end

	return t == "holder" or string.sub(t, 1, 6) == "holder"
end

local function kr_i18n_lookup(key)
	if not key then
		return nil
	end

	local ok, s = pcall(function ()
		return _(key)
	end)

	if ok and type(s) == "string" and s ~= "" and s ~= key then
		return s
	end

	return nil
end

local function kr_tower_display_name(stats, e)
	local t = e.tower and e.tower.type

	if not t then
		return "?"
	end

	local cached = stats.type_names[t]

	if cached then
		return cached
	end

	local info_key = nil

	pcall(function ()
		local E = require("entity_db")

		if E and E.get_template and e.template_name then
			local tt = E:get_template(e.template_name)

			if type(tt) == "table" and type(tt.info) == "table" and type(tt.info.i18n_key) == "string" then
				info_key = tt.info.i18n_key
			end
		end
	end)

	local up = string.upper(t)
	local cands = {}

	local function add(k)
		if k and #cands < 16 then
			cands[#cands + 1] = k
		end
	end

	if info_key then
		add(info_key)

		if not string.find(info_key, "_NAME$") then
			add(info_key .. "_NAME")
		end

		add(info_key .. "_1_NAME")
	end

	add("TOWER_" .. up .. "_1_NAME")
	add("TOWER_" .. up .. "S_NAME")
	add("TOWER_" .. up .. "_NAME")
	add("TOWER_" .. up .. "_2_NAME")
	add("TOWER_" .. up .. "_3_NAME")

	local name = nil

	for _, k in ipairs(cands) do
		local s = kr_i18n_lookup(k)

		if s then
			name = s

			break
		end
	end

	if not name then
		if type(e.info) == "table" and type(e.info.name) == "string" then
			name = e.info.name
		else
			name = string.gsub(t, "_", " ")
			name = string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
		end
	end

	stats.type_names[t] = name

	return name
end

local function kr_category_name(stats, key)
	if key == "hero" then
		return kr_t("英雄单位", "Heroes")
	elseif key == "reinforce" then
		return kr_t("援兵", "Reinforcements")
	elseif key == "spell" then
		return kr_t("法术", "Spells")
	elseif key == "other" then
		return kr_t("其他", "Other")
	elseif string.sub(key, 1, 6) == "tower:" then
		local t = string.sub(key, 7)

		return stats.type_names[t] or t
	end

	return key
end

local kr_tower_icon_cache = {}

local function kr_tower_icon_name(t)
	if not t then
		return nil
	end

	local cached = kr_tower_icon_cache[t]

	if cached ~= nil then
		return cached or nil
	end

	local icon = nil
	local okg, GS = pcall(require, "game_settings")

	if okg and type(GS) == "table" and type(GS.encyclopedia_tower_thumb_fmt) == "string" then
		local okm, md = pcall(require, "data.map_data")

		if okm and type(md) == "table" and type(md.tower_data) == "table" then
			local candidates = {
				"tower_" .. t,
				"tower_" .. t .. "_1"
			}

			for _, want in ipairs(candidates) do
				if not icon then
					for i, td in ipairs(md.tower_data) do
						if type(td) == "table" and td.name == want then
							local idx = tonumber(td.icon) or i
							local okf, nm = pcall(string.format, GS.encyclopedia_tower_thumb_fmt, idx)

							if okf and type(nm) == "string" then
								icon = nm
							end

							break
						end
					end
				end
			end
		end
	end

	if not icon then
		local ok, tm = pcall(require, "data.tower_menus_data")

		if ok and type(tm) == "table" then
			local holder = type(tm.holder) == "table" and tm.holder[1] or nil

			if type(holder) == "table" then
				for _, it in ipairs(holder) do
					if type(it) == "table" and it.preview == t and type(it.image) == "string" then
						icon = it.image

						break
					end
				end
			end

			if not icon then
				local list = tm[t]

				if type(list) == "table" and type(list[1]) == "table" and type(list[1][1]) == "table" and type(list[1][1].image) == "string" then
					icon = list[1][1].image
				end
			end
		end
	end

	kr_tower_icon_cache[t] = icon or false

	return icon
end

local function kr_get_cat(stats, key)
	local cat = stats.by_cat[key]

	if not cat then
		local icon = nil

		if string.sub(key, 1, 6) == "tower:" then
			local t = string.sub(key, 7)

			icon = stats.type_icons[t]

			if icon == nil then
				icon = kr_tower_icon_name(t) or false
				stats.type_icons[t] = icon
			end

			if icon == false then
				icon = nil
			end
		end

		cat = {
			key = key,
			name = kr_category_name(stats, key),
			damage = 0,
			kills = 0,
			icon = icon
		}
		stats.by_cat[key] = cat
	end

	return cat
end

local function kr_stats_new()
	return {
		by_cat = {},
		killed = {},
		bullet_src = {},
		tower_info = {},
		ent_tpl = {},
		is_hero = {},
		soldier_tower = {},
		aura_src = {},
		mod_src = {},
		type_names = {},
		type_icons = {},
		hero_portrait = nil
	}
end

local function kr_stats_prescan(stats, store)
	local ents = store.entities

	if not ents then
		return
	end

	local shooters = nil

	for id, e in pairs(ents) do
		local tpl = e.template_name

		if tpl then
			stats.ent_tpl[id] = tpl
		end

		if e.tower then
			local tt = e.tower.type

			if tt and not kr_is_holder_type(tt) then
				local info = stats.tower_info[id]

				if not info or info.type ~= tt or info.tpl ~= tpl then
					local nm = kr_tower_display_name(stats, e)

					stats.tower_info[id] = {
						type = tt,
						name = nm,
						tpl = tpl
					}
					stats.type_names[tt] = nm
				end
			end
		end

		if e.hero then
			stats.is_hero[id] = true

			if not stats.hero_portrait and type(e.info) == "table" and type(e.info.hero_portrait) == "string" then
				stats.hero_portrait = e.info.hero_portrait
			end
		end

		if e.soldier and e.soldier.tower_id then
			stats.soldier_tower[id] = e.soldier.tower_id
		end

		if e.aura and e.aura.source_id then
			stats.aura_src[id] = e.aura.source_id
		end

		if e.modifier and e.modifier.source_id then
			stats.mod_src[id] = e.modifier.source_id
		end

		if e.bullet then
			local src = e.bullet.source_id

			if src then
				stats.bullet_src[id] = src
			elseif not stats.bullet_src[id] then
				local tn = tpl or ""

				if not (string.find(tn, "^power_") or string.find(tn, "^spell") or string.find(tn, "hero")) then
					if not shooters then
						shooters = {}

						for sid, se in pairs(ents) do
							if se.hero or se.tower and se.tower.type and not kr_is_holder_type(se.tower.type) then
								shooters[#shooters + 1] = se
							end
						end
					end

					if #shooters > 0 and e.pos then
						local bx, by = e.pos.x, e.pos.y
						local best = nil
						local bestd = 300 * 300

						for i = 1, #shooters do
							local se = shooters[i]

							if se.pos then
								local dx = se.pos.x - bx
								local dy = se.pos.y - by
								local d2 = dx * dx + dy * dy

								if d2 < bestd then
									bestd = d2
									best = se.id
								end
							end
						end

						if best then
							stats.bullet_src[id] = best
						end
					end
				end
			end
		end
	end
end

local function kr_resolve_cat(stats, store, id, depth)
	if id == nil then
		return "other"
	end

	depth = depth or 0

	if depth > 8 then
		return "other"
	end

	local e = store.entities and store.entities[id]
	local tpl = e and e.template_name or stats.ent_tpl[id] or ""
	local tinfo = stats.tower_info[id]

	if e then
		if e.tower and e.tower.type and not kr_is_holder_type(e.tower.type) then
			return "tower:" .. e.tower.type
		end

		if e.hero or stats.is_hero[id] then
			return "hero"
		end

		if e.soldier then
			local tid = e.soldier.tower_id or stats.soldier_tower[id]

			if tid then
				local ti = stats.tower_info[tid]

				if not ti and store.entities then
					local te = store.entities[tid]

					if te and te.tower and te.tower.type and not kr_is_holder_type(te.tower.type) then
						ti = {
							type = te.tower.type,
							name = kr_tower_display_name(stats, te),
							tpl = te.template_name
						}
						stats.tower_info[tid] = ti
						stats.type_names[te.tower.type] = ti.name
					end
				end

				if ti then
					return "tower:" .. ti.type
				end
			end

			if string.find(tpl, "^re_") or string.find(tpl, "^soldier_re") or string.find(tpl, "reinforce") then
				return "reinforce"
			end

			if e.owner then
				local oid = type(e.owner) == "table" and e.owner.id or e.owner

				return kr_resolve_cat(stats, store, oid, depth + 1)
			end

			return "reinforce"
		end

		if e.bullet then
			if string.find(tpl, "^power_") or string.find(tpl, "^spell") or string.find(tpl, "fireball") or string.find(tpl, "lightning") then
				return "spell"
			end

			if string.find(tpl, "hero") then
				return "hero"
			end

			local src = e.bullet.source_id or stats.bullet_src[id]

			if src then
				return kr_resolve_cat(stats, store, src, depth + 1)
			end

			return "other"
		end

		if e.aura then
			local src = e.aura.source_id or stats.aura_src[id]

			if src then
				return kr_resolve_cat(stats, store, src, depth + 1)
			end

			if string.find(tpl, "^power_") or string.find(tpl, "spell") or string.find(tpl, "fireball") or string.find(tpl, "scorched") or string.find(tpl, "thunder") or string.find(tpl, "lightning") then
				return "spell"
			end

			if string.find(tpl, "hero") then
				return "hero"
			end

			if e.owner then
				local oid = type(e.owner) == "table" and e.owner.id or e.owner
				local cat = kr_resolve_cat(stats, store, oid, depth + 1)

				if cat ~= "other" then
					return cat
				end
			end

			return "other"
		end

		if e.modifier then
			local msrc = e.modifier.source_id or stats.mod_src[id]

			if msrc then
				local cat = kr_resolve_cat(stats, store, msrc, depth + 1)

				if cat ~= "other" then
					return cat
				end
			end

			if e.owner then
				local oid = type(e.owner) == "table" and e.owner.id or e.owner
				local cat = kr_resolve_cat(stats, store, oid, depth + 1)

				if cat ~= "other" then
					return cat
				end
			end
		end

		if e.user_power then
			if string.find(tpl, "hero") then
				return "hero"
			end

			return "spell"
		end

		if e.owner then
			local oid = type(e.owner) == "table" and e.owner.id or e.owner
			local cat = kr_resolve_cat(stats, store, oid, depth + 1)

			if cat ~= "other" then
				return cat
			end
		end
	end

	if stats.is_hero[id] then
		return "hero"
	end

	if tinfo then
		return "tower:" .. tinfo.type
	end

	local bsrc = stats.bullet_src[id]

	if bsrc then
		return kr_resolve_cat(stats, store, bsrc, depth + 1)
	end

	local asrc = stats.aura_src[id]

	if asrc then
		return kr_resolve_cat(stats, store, asrc, depth + 1)
	end

	local stid = stats.soldier_tower[id]

	if stid then
		local ti = stats.tower_info[stid]

		if ti then
			return "tower:" .. ti.type
		end
	end

	local msrc = stats.mod_src[id]

	if msrc then
		local cat = kr_resolve_cat(stats, store, msrc, depth + 1)

		if cat ~= "other" then
			return cat
		end
	end

	if string.find(tpl, "hero") then
		return "hero"
	end

	if string.find(tpl, "^power_") or string.find(tpl, "^spell") or string.find(tpl, "fireball") or string.find(tpl, "scorched") or string.find(tpl, "thunder") or string.find(tpl, "lightning") then
		return "spell"
	end

	if string.find(tpl, "^re_") or string.find(tpl, "^soldier_re") or string.find(tpl, "reinforce") then
		return "reinforce"
	end

	return "other"
end

local kr_DR_KILL = 2

local function kr_stats_accumulate(stats, store, remaining)
	local dq = store.damage_queue

	if not dq then
		return
	end

	local ents = store.entities

	for i = 1, #dq do
		local d = dq[i]

		if d and type(d.damage_applied) == "number" and d.damage_applied > 0 then
			local tid = d.target_id
			local rem = remaining[tid]

			if rem and rem > 0 then
				local e = ents and ents[tid]

				if e and e.enemy then
					local applied = d.damage_applied
					local eff = applied <= rem and applied or rem

					remaining[tid] = rem - eff

					local catkey = kr_resolve_cat(stats, store, d.source_id)
					local cat = kr_get_cat(stats, catkey)

					cat.damage = cat.damage + eff

					if d.damage_result and kr_bit.band(d.damage_result, kr_DR_KILL) ~= 0 then
						if not stats.killed[tid] then
							stats.killed[tid] = true
							cat.kills = cat.kills + 1
						end
					end
				end
			end
		end
	end
end

local function kr_stats_on_health(orig, self, dt, ts, store)
	local stats = store and store.kr_stats

	if not stats or not kr_cfg or not kr_cfg.stats_enabled then
		return orig(self, dt, ts, store)
	end

	local ok1, err1 = pcall(kr_stats_prescan, stats, store)

	if not ok1 then
		log.error("kr_stats: prescan failed: %s", tostring(err1))
	end

	local remaining = {}

	if store.entities then
		for id, e in pairs(store.entities) do
			if e.enemy and e.health and not e.health.dead and (e.health.hp or 0) > 0 then
				remaining[id] = e.health.hp
			end
		end
	end

	local r1, r2 = orig(self, dt, ts, store)

	if store.kr_stats == stats then
		local ok2, err2 = pcall(kr_stats_accumulate, stats, store, remaining)

		if not ok2 then
			log.error("kr_stats: accumulate failed: %s", tostring(err2))
		end
	end

	return r1, r2
end

local function kr_stats_reset(store)
	if not store then
		return
	end

	store.kr_stats = kr_stats_new()
end

local function kr_install_stats_hook()
	if kr_state.stats_hooked then
		return
	end

	local ok, systems = pcall(require, "systems")

	if not ok or type(systems) ~= "table" or not systems.health or type(systems.health.on_update) ~= "function" then
		log.error("kr_stats: failed to hook health system: %s", tostring(systems))

		return
	end

	kr_state.stats_hooked = true

	local orig = systems.health.on_update

	systems.health.on_update = function (self, dt, ts, store)
		return kr_stats_on_health(orig, self, dt, ts, store)
	end
end

-- ---------- keybind configuration ----------
local function kr_apply_keybinds(gui)
	if not gui or not kr_cfg then
		return
	end

	local keymap = kr_cfg.keys
	local ks = gui.key_shortcuts

	if not ks then
		return
	end

	ks.pow_1 = keymap.pow_1
	ks.pow_2 = keymap.pow_2
	ks.pow_3 = keymap.pow_3
	ks.hero_1 = keymap.hero_1
	ks.hero_2 = keymap.hero_2
	ks.hero_3 = keymap.hero_3
	ks.wave = keymap.wave
	ks.bag = keymap.bag

	if KR_GAME == "kr2" then
		ks.bag = keymap.bag
		ks.item_coins = keymap.item_coins
		ks.item_hearts = keymap.item_hearts
		ks.item_freeze = keymap.item_freeze
		ks.item_dynamite = keymap.item_dynamite
		ks.item_atomic_freeze = keymap.item_atomic_freeze
		ks.item_atomic_bomb = keymap.item_atomic_bomb
		ks.all_items = {
			[keymap.item_coins] = "coins",
			[keymap.item_hearts] = "hearts",
			[keymap.item_freeze] = "freeze",
			[keymap.item_dynamite] = "dynamite",
			[keymap.item_atomic_freeze] = "atomic_freeze",
			[keymap.item_atomic_bomb] = "atomic_bomb"
		}
	end
end

local function kr_on_config_changed(keys_changed)
	kr_save_config()

	if keys_changed then
		kr_sync_storage_keys()
	end

	local gui = kr_active_gui()

	if gui then
		if keys_changed then
			kr_apply_keybinds(gui)
		end

		kr_apply_speed_value(gui)
		kr_refresh_speed_buttons(gui)
	end
end

-- ---------- advanced settings modal ----------
local function kr_pretty_key(key)
	if not key then
		return "?"
	end

	local zh = kr_locale_is_zh()
	local map = {
		space = zh and "空格" or "Space",
		["return"] = zh and "回车" or "Enter",
		escape = "Esc",
		tab = "Tab",
		backspace = zh and "退格" or "Bksp",
		delete = "Del",
		up = "↑",
		down = "↓",
		left = "←",
		right = "→",
		lshift = "LShift",
		rshift = "RShift",
		lctrl = "LCtrl",
		rctrl = "RCtrl",
		lalt = "LAlt",
		ralt = "RAlt",
		capslock = "Caps",
		["`"] = "`",
		["-"] = "-",
		["="] = "=",
		["["] = "[",
		["]"] = "]",
		["\\"] = "\\",
		[";"] = ";",
		["'"] = "'",
		[","] = ",",
		["."] = ".",
		["/"] = "/"
	}

	if map[key] then
		return map[key]
	end

	if string.match(key, "^f%d+$") then
		return string.upper(key)
	end

	if #key == 1 then
		return string.upper(key)
	end

	return string.upper(string.sub(key, 1, 1)) .. string.sub(key, 2)
end

local function kr_adv_key_actions()
	local a = {}

	local function add(key, label, patch)
		a[#a + 1] = {
			key = key,
			label = label,
			patch = patch
		}
	end

	add("toggle_fast", kr_t("倍速开关", "Toggle fast-forward"), true)
	add("toggle_slow", kr_t("时停开关", "Toggle time-stop"), true)
	add("toggle_timer", kr_t("计时器开关", "Toggle timer"), true)
	add("hide_ui", kr_t("隐藏界面", "Toggle HUD"), true)
	add("pow_1", kr_t("技能 1", "Power 1"), false)
	add("pow_2", kr_t("技能 2", "Power 2"), false)

	if KR_GAME == "kr3" then
		add("pow_3", kr_t("技能 3", "Power 3"), false)
	end

	add("hero_1", kr_t("英雄 1", "Hero 1"), false)

	if KR_GAME == "kr3" then
		add("hero_2", kr_t("英雄 2", "Hero 2"), false)
		add("hero_3", kr_t("英雄 3", "Hero 3"), false)
	end

	add("command", kr_t("指挥英雄", "Command hero"), false)
	add("pause", kr_t("暂停 / 取消", "Pause / Back"), false)
	add("wave", kr_t("下一波", "Next wave"), false)
	add("wave_enter", kr_t("下一波（回车）", "Next wave (Enter)"), false)

	if KR_GAME == "kr2" then
		add("bag", kr_t("道具袋", "Item bag"), false)
		add("item_coins", kr_t("金币道具", "Gold item"), false)
		add("item_hearts", kr_t("爱心道具", "Heart item"), false)
		add("item_freeze", kr_t("冰冻道具", "Freeze item"), false)
		add("item_dynamite", kr_t("炸药道具", "Dynamite item"), false)
		add("item_atomic_freeze", kr_t("原子冰冻", "Atomic freeze"), false)
		add("item_atomic_bomb", kr_t("原子炸弹", "Atomic bomb"), false)
	end

	return a
end

local function kr_rect_contains(r, x, y)
	return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

local function kr_adv_layout(w, h)
	kr_ensure_config()

	local L = {}
	local compact = w < 720
	local ui_scale
	local panel_w

	if compact then
		local mx = math.max(6, math.floor(w * 0.02))

		panel_w = w - 2 * mx
		ui_scale = kr_clamp(panel_w / 470, 0.78, 1.0)
	else
		ui_scale = kr_clamp(math.min(w / 1280, h / 720), 0.72, 1.65)

		local mx = math.max(16, math.floor(w * 0.025))

		panel_w = math.min(w - 2 * mx, math.floor(760 * ui_scale))
	end

	local function S(n)
		return math.max(1, math.floor(n * ui_scale + 0.5))
	end

	local bg_s = panel_w / 698
	local top_h = math.floor(132 * bg_s + 0.5)
	local bot_h = math.floor(47 * bg_s + 0.5)
	local title_cy_rel = math.floor(54 * bg_s + 0.5)
	local plaque_bottom = math.floor(104 * bg_s + 0.5)
	local tabs_y_rel = plaque_bottom + math.max(4, S(6))
	local tab_h = S(34)
	local content_y_rel = tabs_y_rel + tab_h + S(8)
	local inner_x = math.floor(30 * bg_s + 0.5) + S(12)

	if inner_x * 2 > panel_w - 160 then
		inner_x = math.max(10, S(14))
	end

	local footer_h = S(40)
	local gap_footer = S(10)
	local bottom_gap = S(10)
	local actions = kr_adv_key_actions()
	local key_rows = math.ceil(#actions / 2)
	local content_des = math.max(S(56) * 5, S(38) * key_rows)
	local desired_h = content_y_rel + content_des + gap_footer + footer_h + bottom_gap + bot_h
	local margin_y = compact and 6 or math.max(12, math.floor(h * 0.03))
	local panel_h = math.min(h - 2 * margin_y, desired_h)
	local panel_x = math.floor((w - panel_w) / 2)
	local panel_y = math.max(0, math.floor((h - panel_h) / 2))

	L.compact = compact
	L.small = compact
	L.ui_scale = ui_scale
	L.bg_scale = bg_s
	L.panel = {
		x = panel_x,
		y = panel_y,
		w = panel_w,
		h = panel_h
	}
	L.pad = inner_x
	L.font_title = math.max(14, S(24))
	L.font_tab = math.max(11, S(17))
	L.font_normal = math.max(11, S(17))
	L.font_small = math.max(10, S(15))
	L.title = {
		text = kr_t("高级设置", "Advanced Settings"),
		x = panel_x,
		y = panel_y + title_cy_rel
	}

	local close_w = S(34)
	local close_h = math.max(14, math.floor(close_w * 32 / 34 + 0.5))

	L.close = {
		x = panel_x + panel_w - S(50),
		y = panel_y + S(18),
		w = close_w,
		h = close_h
	}

	local content_x = panel_x + inner_x
	local content_w = panel_w - 2 * inner_x
	local footer_y = panel_y + panel_h - bot_h - bottom_gap - footer_h
	local content_y = panel_y + content_y_rel
	local content_h = footer_y - gap_footer - content_y

	if content_h < 20 then
		content_h = 20
	end

	local reset_w = S(112)
	local done_w = S(108)

	L.reset = {
		x = content_x,
		y = footer_y,
		w = reset_w,
		h = footer_h,
		label = kr_t("恢复默认", "Reset")
	}
	L.done = {
		x = content_x + content_w - done_w,
		y = footer_y,
		w = done_w,
		h = footer_h,
		label = kr_t("完成", "Done")
	}
	L.footer_y = footer_y
	L.footer_gap = gap_footer

	local tabs_y = panel_y + tabs_y_rel
	local tab_w = S(132)
	local tab_gap = S(14)
	local max_tabs_w = panel_w - 2 * inner_x

	if tab_w * 2 + tab_gap > max_tabs_w then
		tab_w = math.max(56, math.floor((max_tabs_w - tab_gap) / 2))
	end

	local tx = panel_x + math.floor((panel_w - (tab_w * 2 + tab_gap)) / 2)

	L.tabs = {}

	for i, t in ipairs({
		{ id = 1, label = kr_t("常规", "General") },
		{ id = 2, label = kr_t("键位", "Keybinds") }
	}) do
		L.tabs[i] = {
			id = t.id,
			label = t.label,
			x = tx,
			y = tabs_y,
			w = tab_w,
			h = tab_h
		}
		tx = tx + tab_w + tab_gap
	end

	L.content = {
		x = content_x,
		y = content_y,
		w = content_w,
		h = content_h
	}
	L.rows = {}

	if kr_state.adv.tab == 1 then
		local defs = {
			{
				field = "fast_rate",
				label = kr_t("倍速倍率", "Fast-forward rate"),
				kind = "step",
				step = 0.25,
				min = 1.1,
				max = 10.0
			},
			{
				field = "slow_rate",
				label = kr_t("时停倍率", "Time-stop rate"),
				kind = "step",
				step = 0.05,
				min = 0.1,
				max = 0.95
			},
			{
				field = "timer_enabled",
				label = kr_t("关卡计时器", "Level timer"),
				kind = "toggle"
			},
			{
				field = "countdown_enabled",
				label = kr_t("技能倒计时", "Ability countdown"),
				kind = "toggle"
			},
			{
				field = "stats_enabled",
				label = kr_t("战绩统计", "Battle stats"),
				kind = "toggle"
			}
		}
		local row_h = math.min(S(58), math.floor(content_h / #defs))

		if row_h < 1 then
			row_h = 1
		end

		local total_h = row_h * #defs
		local start_y = content_y + math.max(0, math.floor((content_h - total_h) * 0.5))
		local ctrl_h = math.max(16, math.min(row_h - S(10), S(38)))

		for i, def in ipairs(defs) do
			local ry = start_y + (i - 1) * row_h
			local cy = ry + math.floor((row_h - ctrl_h) / 2)
			local row = {
				kind = def.kind,
				field = def.field,
				label = def.label,
				y = ry,
				h = row_h,
				label_x = content_x + S(5),
				label_y = ry + math.floor((row_h - L.font_normal * 1.3) / 2)
			}

			if def.kind == "toggle" then
				local bw = math.min(S(84), math.floor(content_w * 0.34))

				row.btn = {
					x = content_x + content_w - bw,
					y = cy,
					w = bw,
					h = ctrl_h
				}
			else
				local mw = S(42)
				local vw = math.min(S(86), math.floor(content_w * 0.28))
				local total_w = mw * 2 + vw
				local sx = content_x + content_w - total_w

				row.minus = {
					x = sx,
					y = cy,
					w = mw,
					h = ctrl_h
				}
				row.value = {
					x = sx + mw,
					y = cy,
					w = vw,
					h = ctrl_h
				}
				row.plus = {
					x = sx + mw + vw,
					y = cy,
					w = mw,
					h = ctrl_h
				}
				row.step = def.step
				row.min = def.min
				row.max = def.max
			end

			L.rows[#L.rows + 1] = row
		end
	else
		local n = #actions
		local rows_per_col = math.max(1, math.ceil(n / 2))
		local col_gap = S(24)
		local col_w = math.floor((content_w - col_gap) / 2)
		local row_h = math.min(S(40), math.floor(content_h / rows_per_col))

		if row_h < 1 then
			row_h = 1
		end

		local total_h = row_h * rows_per_col
		local start_y = content_y + math.max(0, math.floor((content_h - total_h) * 0.5))
		local key_w = math.min(S(100), math.floor(col_w * 0.42))
		local key_h = math.max(14, math.min(row_h - S(6), S(30)))

		for i, act in ipairs(actions) do
			local col = (i - 1) >= rows_per_col and 1 or 0
			local r = (i - 1) % rows_per_col
			local rx = content_x + col * (col_w + col_gap)
			local ry = start_y + r * row_h
			local by = ry + math.floor((row_h - key_h) / 2)

			L.rows[#L.rows + 1] = {
				kind = "key",
				key = act.key,
				label = act.label,
				patch = act.patch,
				y = ry,
				h = row_h,
				label_x = rx + S(5),
				label_y = ry + math.floor((row_h - L.font_normal * 1.3) / 2),
				btn = {
					x = rx + col_w - key_w,
					y = by,
					w = key_w,
					h = key_h
				}
			}
		end
	end

	return L
end

local function kr_adv_assign_key(action, key)
	if not action or not key or key == "escape" or key == "unknown" then
		return
	end

	local keys = kr_cfg.keys
	local old = keys[action]

	if old == key then
		return
	end

	for other, val in pairs(keys) do
		if other ~= action and val == key then
			keys[other] = old
		end
	end

	keys[action] = key
	kr_on_config_changed(true)
end

local function kr_adv_set_field_step(row, dir)
	local field = row.field
	local val = kr_cfg[field] or 0

	if field == "fast_rate" then
		val = kr_clamp(math.floor((val + dir * row.step) * 100 + 0.5) / 100, row.min, row.max)
	else
		val = kr_clamp(math.floor((val + dir * row.step) * 100 + 0.5) / 100, row.min, row.max)
	end

	kr_cfg[field] = val
	kr_on_config_changed(false)
end

local function kr_open_advanced_settings()
	kr_ensure_config()

	kr_state.adv.open = true
	kr_state.adv.tab = 1
	kr_state.adv.capturing = nil
end

local function kr_close_advanced_settings()
	kr_state.adv.open = false
	kr_state.adv.capturing = nil
end

local function kr_adv_mousepressed(x, y, button)
	if button ~= 1 then
		return
	end

	local w, h = love.graphics.getDimensions()
	local L = kr_adv_layout(w, h)

	if kr_rect_contains(L.close, x, y) then
		kr_close_advanced_settings()

		return
	end

	if kr_rect_contains(L.done, x, y) then
		kr_close_advanced_settings()

		return
	end

	if kr_rect_contains(L.reset, x, y) then
		kr_cfg = kr_deepcopy(KR_CFG_DEFAULTS)
		kr_state.adv.capturing = nil
		kr_on_config_changed(true)

		return
	end

	for _, tab in ipairs(L.tabs) do
		if kr_rect_contains(tab, x, y) then
			kr_state.adv.tab = tab.id
			kr_state.adv.capturing = nil

			return
		end
	end

	for _, row in ipairs(L.rows) do
		if row.kind == "toggle" and kr_rect_contains(row.btn, x, y) then
			kr_cfg[row.field] = not kr_cfg[row.field]
			kr_on_config_changed(false)

			return
		elseif row.kind == "step" then
			if kr_rect_contains(row.minus, x, y) then
				kr_adv_set_field_step(row, -1)

				return
			elseif kr_rect_contains(row.plus, x, y) then
				kr_adv_set_field_step(row, 1)

				return
			end
		elseif row.kind == "key" and kr_rect_contains(row.btn, x, y) then
			kr_state.adv.capturing = row.key

			return
		end
	end
end

local function kr_adv_key(key, isrepeat)
	if not kr_state.adv.open then
		return false
	end

	if kr_state.adv.capturing then
		if not isrepeat then
			if key == "escape" then
				kr_state.adv.capturing = nil
			else
				kr_adv_assign_key(kr_state.adv.capturing, key)
				kr_state.adv.capturing = nil
			end
		end

		return true
	end

	if isrepeat then
		return true
	end

	if key == "escape" then
		kr_close_advanced_settings()
	elseif key == "tab" then
		kr_state.adv.tab = kr_state.adv.tab == 1 and 2 or 1
	end

	return true
end

local function kr_truncate_text(font, text, max_w)
	if font:getWidth(text) <= max_w then
		return text
	end

	local s = tostring(text)

	while #s > 1 and font:getWidth(s .. "...") > max_w do
		s = string.sub(s, 1, #s - 1)
	end

	return s .. "..."
end

local kr_ui_atlases_loaded = {}
local kr_ui_quad_cache = {}

local function kr_ui_spriter(name)
	if type(name) ~= "string" then
		return nil
	end

	local ok, res = pcall(function ()
		local I = require("klove.image_db")
		local ss = I:s(name, true)

		if not ss then
			local order = {}

			local added = {}

			local function add(atlas)
				if not kr_ui_atlases_loaded[atlas] and not added[atlas] then
					added[atlas] = true
					order[#order + 1] = atlas
				end
			end

			if string.sub(name, 1, 8) == "options_" then
				add("view_options")
			elseif string.sub(name, 1, 11) == "levelSelect" then
				add("screen_map")
			elseif string.sub(name, 1, 14) == "encyclopedia_t" then
				add("encyclopedia_thumbs")
			elseif string.sub(name, 1, 6) == "hero_p" then
				add("gui_portraits")
				add("gui_common")
			elseif string.sub(name, 1, 4) == "fire" or string.sub(name, 1, 6) == "reinfo" or string.sub(name, 1, 12) == "heroPortrait" or string.sub(name, 1, 12) == "power_button" then
				add("gui_common")
			end

			add("view_options")
			add("screen_map")
			add("encyclopedia_thumbs")
			add("gui_common")
			add("gui_portraits")

			for _, atlas in ipairs(order) do
				kr_ui_atlases_loaded[atlas] = true
				pcall(function ()
					I:load_atlas(1, KR_PATH_ASSETS_GAME_TARGET .. "/images/fullhd", atlas)
				end)
				ss = I:s(name, true)

				if ss then
					break
				end
			end
		end

		if not ss or not ss.quad then
			return nil
		end

		local img = I:i(ss.atlas, true)

		if not img then
			return nil
		end

		local fq = ss.f_quad or { 0, 0, 1, 1 }
		local vx, vy, vw, vh = fq[1] or 0, fq[2] or 0, fq[3] or 1, fq[4] or 1
		local pok, vp = pcall(function ()
			return { ss.quad:getViewport() }
		end)

		if pok and vp and vp[1] then
			vx, vy, vw, vh = vp[1], vp[2], vp[3], vp[4]
		end

		return {
			img = img,
			quad = ss.quad,
			qw = fq[3] or vw or 1,
			qh = fq[4] or vh or 1,
			vx = vx,
			vy = vy,
			vw = vw,
			vh = vh,
			sw = (type(ss.size) == "table" and ss.size[1]) or fq[3] or 1,
			sh = (type(ss.size) == "table" and ss.size[2]) or fq[4] or 1,
			trim = type(ss.trim) == "table" and ss.trim or { 0, 0, 0, 0 }
		}
	end)

	if ok then
		return res
	end

	return nil
end

local function kr_ui_new_quad(x, y, w, h, img)
	if w <= 0 or h <= 0 then
		return nil
	end

	local iw, ih

	if img.getDimensions then
		iw, ih = img:getDimensions()
	else
		iw, ih = img:getWidth(), img:getHeight()
	end

	local ok, q = pcall(love.graphics.newQuad, x, y, w, h, iw, ih)

	if not ok then
		ok, q = pcall(love.graphics.newQuad, x, y, w, h, img)
	end

	return ok and q or nil
end

local function kr_ui_sub_quad(sp, rx, ry, rw, rh)
	local key = table.concat({ tostring(sp.vx), tostring(sp.vy), tostring(rx), tostring(ry), tostring(rw), tostring(rh) }, ",")
	local q = kr_ui_quad_cache[key]

	if q == nil then
		q = kr_ui_new_quad((sp.vx or 0) + rx, (sp.vy or 0) + ry, rw, rh, sp.img) or false
		kr_ui_quad_cache[key] = q
	end

	return q or nil
end

local function kr_draw_ui_sprite(name, x, y, w, h)
	local sp = kr_ui_spriter(name)

	if not sp then
		return false
	end

	love.graphics.draw(sp.img, sp.quad, x, y, 0, w / sp.qw, h / sp.qh)

	return true
end

local function kr_draw_ui_sprite_logical(sp, x, y, box_w, box_h)
	if not sp then
		return false
	end

	local sw, sh = sp.sw or sp.qw, sp.sh or sp.qh
	local scale = math.min(box_w / sw, box_h / sh)
	local ox = x + (box_w - sw * scale) * 0.5
	local oy = y + (box_h - sh * scale) * 0.5
	local tr = sp.trim or { 0, 0, 0, 0 }

	love.graphics.draw(sp.img, sp.quad, ox + (tr[1] or 0) * scale, oy + (tr[2] or 0) * scale, 0, scale, scale)

	return true
end

local function kr_draw_ui_sprite_logical_region(sp, x, y, box_w, box_h, crop)
	if not sp or not crop then
		return false
	end

	local sw, sh = sp.sw or sp.qw, sp.sh or sp.qh
	local tr = sp.trim or { 0, 0, 0, 0 }
	local vis_x0, vis_y0 = tr[1] or 0, tr[2] or 0
	local vis_x1, vis_y1 = sw - (tr[3] or 0), sh - (tr[4] or 0)
	local cx0, cy0 = crop[1] or 0, crop[2] or 0
	local cx1, cy1 = crop[3] or sw, crop[4] or sh
	local ix0, iy0 = math.max(cx0, vis_x0), math.max(cy0, vis_y0)
	local ix1, iy1 = math.min(cx1, vis_x1), math.min(cy1, vis_y1)

	if ix1 <= ix0 or iy1 <= iy0 then
		return false
	end

	local cw, ch = cx1 - cx0, cy1 - cy0

	if cw <= 0 or ch <= 0 then
		return false
	end

	local scale = math.min(box_w / cw, box_h / ch)
	local ox = x + (box_w - cw * scale) * 0.5
	local oy = y + (box_h - ch * scale) * 0.5
	local q = kr_ui_sub_quad(sp, ix0 - vis_x0, iy0 - vis_y0, ix1 - ix0, iy1 - iy0)

	if not q then
		return false
	end

	love.graphics.draw(sp.img, q, ox + (ix0 - cx0) * scale, oy + (iy0 - cy0) * scale, 0, scale, scale)

	return true
end

local function kr_draw_ui_sprite_fit(sp, x, y, box_w, box_h)
	if not sp then
		return false
	end

	local scale = math.min(box_w / sp.qw, box_h / sp.qh)
	local dw, dh = sp.qw * scale, sp.qh * scale

	love.graphics.draw(sp.img, sp.quad, x + (box_w - dw) * 0.5, y + (box_h - dh) * 0.5, 0, scale, scale)

	return true
end

local function kr_draw_options_bg(x, y, w, h, alpha)
	local a = alpha or 255
	local sp = kr_ui_spriter("options_bg_notxt")

	if not sp or not sp.vx then
		love.graphics.setColor(36, 27, 18, a)
		love.graphics.rectangle("fill", x, y, w, h, 12, 12, 8)
		love.graphics.setColor(196, 158, 86, a)
		love.graphics.setLineWidth(2)
		love.graphics.rectangle("line", x + 2, y + 2, w - 4, h - 4, 10, 10, 8)
		love.graphics.setLineWidth(1)

		return
	end

	local gr = love.graphics
	local sw, sh = sp.qw, sp.qh
	local s = w / sw
	local top_h = math.floor(132 * s + 0.5)
	local bot_h = math.floor(47 * s + 0.5)

	if top_h + bot_h > h * 0.78 then
		local k = h * 0.78 / (top_h + bot_h)

		top_h = math.floor(top_h * k)
		bot_h = math.floor(bot_h * k)
	end

	local side_w = 30 * s
	local function slice(rx, ry, rw, rh, dx, dy, dw, dh)
		if dw <= 0 or dh <= 0 or rw <= 0 or rh <= 0 then
			return
		end

		local q = kr_ui_sub_quad(sp, rx, ry, rw, rh)

		if q then
			gr.setColor(255, 255, 255, a)
			gr.draw(sp.img, q, dx, dy, 0, dw / rw, dh / rh)
		end
	end

	local wood_top = 124
	local wood_bot = sh - 42
	local mid_top = y + top_h - 2
	local mid_h = (y + h - bot_h + 2) - mid_top

	slice(26, wood_top, sw - 52, wood_bot - wood_top, x + side_w * 0.55, mid_top, w - side_w * 1.1, mid_h)
	slice(0, 118, 30, sh - 118 - 38, x, y + top_h - 8, side_w, h - top_h - bot_h + 16)
	slice(sw - 30, 118, 30, sh - 118 - 38, x + w - side_w, y + top_h - 8, side_w, h - top_h - bot_h + 16)

	local cw = 46
	local plaque_x, plaque_w = 176, 350
	local right_bar_x = plaque_x + plaque_w
	local top_slices = {
		{ 0, cw, 0, cw * s },
		{ cw, plaque_x - cw, cw * s, (plaque_x - cw) * s },
		{ plaque_x, plaque_w, plaque_x * s, plaque_w * s },
		{ right_bar_x, sw - cw - right_bar_x, right_bar_x * s, (sw - cw - right_bar_x) * s },
		{ sw - cw, cw, (sw - cw) * s, cw * s }
	}

	for i = 1, #top_slices do
		local p = top_slices[i]

		slice(p[1], 0, p[2], 132, x + p[3], y, p[4], top_h)
	end

	local by = y + h - bot_h

	slice(0, sh - 47, cw, 47, x, by, cw * s, bot_h)
	slice(cw, sh - 47, sw - 2 * cw, 47, x + cw * s, by, (sw - 2 * cw) * s, bot_h)
	slice(sw - cw, sh - 47, cw, 47, x + (sw - cw) * s, by, cw * s, bot_h)
end

local kr_style_text = { 233, 233, 178 }
local kr_style_gold = { 246, 228, 132 }
local kr_style_title = { 250, 246, 214 }

local function kr_print_shadow(text, x, y, font, color, alpha)
	local gr = love.graphics
	local a = alpha or 255

	gr.setFont(font)
	gr.setColor(18, 12, 7, math.floor(a * 0.82))
	gr.print(text, x + 1.2, y + 1.5)
	gr.setColor(color[1], color[2], color[3], a)
	gr.print(text, x, y)
end

local function kr_print_shadow_center(text, x, y, w, font, color, alpha)
	local gr = love.graphics
	local a = alpha or 255
	local th = font:getHeight()
	local ty = y - th * 0.5

	gr.setFont(font)
	gr.setColor(18, 12, 7, math.floor(a * 0.82))
	gr.printf(text, x + 1.2, ty + 1.5, w, "center")
	gr.setColor(color[1], color[2], color[3], a)
	gr.printf(text, x, ty, w, "center")
end

local function kr_draw_game_button(rect, text, font, opts)
	local gr = love.graphics
	local opts = opts or {}
	local mx, my = love.mouse.getPosition()
	local hover = kr_rect_contains(rect, mx, my)
	local alpha = opts.alpha or 255
	local active = opts.active
	local img_name = (hover or active) and "options_button_bg_0002" or "options_button_bg_0001"

	gr.setColor(255, 255, 255, alpha)

	if not kr_draw_ui_sprite(img_name, rect.x, rect.y, rect.w, rect.h) then
		gr.setColor(60, 44, 28, alpha)
		gr.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 7, 7, 6)
		gr.setColor(226, 200, 140, alpha)
		gr.setLineWidth(2)
		gr.rectangle("line", rect.x + 1, rect.y + 1, rect.w - 2, rect.h - 2, 7, 7, 6)
		gr.setLineWidth(1)
	end

	local tc = opts.text_color or (active and kr_style_gold or (hover and kr_style_gold or kr_style_text))
	local th = font:getHeight()
	local ty = rect.y + (rect.h - th) * 0.5

	gr.setFont(font)
	gr.setColor(18, 12, 7, math.floor(alpha * 0.8))
	gr.printf(text, rect.x + 1.2, ty + 1.5, rect.w, "center")
	gr.setColor(tc[1], tc[2], tc[3], alpha)
	gr.printf(text, rect.x, ty, rect.w, "center")
end

local function kr_draw_close_button(rect, font, alpha)
	local a = alpha or 255
	local mx, my = love.mouse.getPosition()
	local hover = kr_rect_contains(rect, mx, my)
	local pressed = hover and love.mouse.isDown(1)
	local name = pressed and "levelSelect_closeBtn_0003" or (hover and "levelSelect_closeBtn_0002" or "levelSelect_closeBtn_0001")
	local sp = kr_ui_spriter(name)

	if sp then
		love.graphics.setColor(255, 255, 255, a)
		kr_draw_ui_sprite_logical(sp, rect.x, rect.y, rect.w, rect.h)

		return true
	end

	kr_draw_game_button(rect, "X", font, { alpha = a })

	return false
end

local function kr_draw_advanced_modal()
	if not kr_state.adv.open then
		return
	end

	kr_ensure_config()

	local gr = love.graphics
	local w, h = gr.getDimensions()
	local L = kr_adv_layout(w, h)
	local P = L.panel
	local cr, cg, cb, ca = gr.getColor()
	local old_font = gr.getFont()

	gr.origin()
	gr.setColor(12, 9, 6, 178)
	gr.rectangle("fill", 0, 0, w, h)
	kr_draw_options_bg(P.x, P.y, P.w, P.h, 255)

	local title_font = kr_font("h", L.font_title)

	kr_print_shadow_center(L.title.text, P.x, L.title.y, P.w, title_font, kr_style_title, 255)
	kr_draw_close_button(L.close, kr_font("button", L.font_small), 255)

	local tab_font = kr_font("button", L.font_tab)

	for _, tab in ipairs(L.tabs) do
		local active = kr_state.adv.tab == tab.id

		kr_draw_game_button(tab, tab.label, tab_font, { active = active })
	end

	local normal_font = kr_font("h", L.font_normal)
	local small_font = kr_font("h", L.font_small)
	local button_font = kr_font("button", L.font_small)
	local label_color = kr_style_text

	if kr_state.adv.tab == 1 then
		for i, row in ipairs(L.rows) do
			if i > 1 then
				local ly = row.y

				gr.setColor(0, 0, 0, 90)
				gr.rectangle("fill", L.content.x + 4, ly, L.content.w - 8, 1)
				gr.setColor(255, 228, 176, 28)
				gr.rectangle("fill", L.content.x + 4, ly + 1, L.content.w - 8, 1)
			end

			kr_print_shadow(row.label, row.label_x, row.label_y, normal_font, label_color, 255)

			if row.kind == "toggle" then
				local on = kr_cfg[row.field] and true or false

				kr_draw_game_button(row.btn, on and kr_t("开启", "ON") or kr_t("关闭", "OFF"), button_font, {
					active = on,
					text_color = on and kr_style_gold or kr_style_text
				})
			else
				kr_draw_game_button(row.minus, "-", button_font, nil)
				kr_draw_game_button(row.plus, "+", button_font, nil)

				local vr = row.value

				gr.setColor(255, 255, 255, 255)

				if not kr_draw_ui_sprite("options_barBg", vr.x, vr.y, vr.w, vr.h) then
					gr.setColor(28, 20, 13, 230)
					gr.rectangle("fill", vr.x, vr.y, vr.w, vr.h, 5, 5, 4)
				end

				local val = kr_cfg[row.field] or 0
				local text = string.format("%.2fx", val)

				kr_print_shadow_center(text, vr.x, vr.y + vr.h * 0.5, vr.w, button_font, kr_style_gold, 255)
			end
		end
	else
		local mid_x = L.content.x + math.floor(L.content.w * 0.5)

		gr.setColor(0, 0, 0, 90)
		gr.rectangle("fill", mid_x, L.content.y + 2, 1, L.content.h - 4)
		gr.setColor(255, 228, 176, 26)
		gr.rectangle("fill", mid_x + 1, L.content.y + 2, 1, L.content.h - 4)

		for _, row in ipairs(L.rows) do
			local capturing = kr_state.adv.capturing == row.key
			local col = row.patch and kr_style_gold or label_color
			local max_label_w = row.btn.x - row.label_x - 8
			local label = kr_truncate_text(normal_font, row.label, max_label_w)

			kr_print_shadow(label, row.label_x, row.label_y, normal_font, col, 255)

			local key = kr_cfg.keys[row.key]
			local klabel = capturing and kr_t("按键...", "...") or kr_pretty_key(key)

			kr_draw_game_button(row.btn, klabel, button_font, {
				active = capturing,
				text_color = capturing and kr_style_gold or kr_style_title
			})
		end

		if kr_state.adv.capturing then
			local hint = kr_t("请按下新的按键，Esc 取消", "Press a key, Esc to cancel")
			local hint_font = kr_font("h", L.font_small)
			local pad = math.floor(8 * L.ui_scale + 0.5)
			local hx = L.reset.x + L.reset.w + pad
			local hw = L.done.x - pad - hx

			if hw > 60 then
				kr_print_shadow_center(hint, hx, L.reset.y + L.reset.h * 0.5, hw, hint_font, kr_style_gold, 255)
			end
		end
	end

	local line_y = L.footer_y - math.floor(L.footer_gap * 0.5)

	gr.setColor(0, 0, 0, 90)
	gr.rectangle("fill", L.content.x + 4, line_y, L.content.w - 8, 1)
	gr.setColor(255, 228, 176, 26)
	gr.rectangle("fill", L.content.x + 4, line_y + 1, L.content.w - 8, 1)

	local footer_font = kr_font("button", L.font_small)

	kr_draw_game_button(L.reset, L.reset.label, footer_font, { text_color = kr_style_text })
	kr_draw_game_button(L.done, L.done.label, footer_font, { active = true, text_color = kr_style_gold })

	gr.setColor(cr, cg, cb, ca)

	if old_font then
		gr.setFont(old_font)
	end
end

-- ---------- settlement stats panel ----------
local function kr_fmt_int(n)
	n = math.floor((n or 0) + 0.5)

	local out = tostring(n)

	while true do
		local new, cnt = string.gsub(out, "^(-?%d+)(%d%d%d)", "%1,%2")

		out = new

		if cnt == 0 then
			break
		end
	end

	return out
end

local function kr_stats_icon_entries(cat, stats, gui)
	local key = cat.key

	if type(key) == "string" then
		if string.sub(key, 1, 6) == "tower:" then
			local t = string.sub(key, 7)
			local name = kr_tower_icon_name(t) or cat.icon

			if name then
				return { { name = name } }
			end
		elseif key == "spell" then
			if KR_GAME == "kr3" then
				return { { name = "power_button_icons_0017" }, { name = "power_button_mask_0001" } }
			else
				return { { name = "fire_0001" } }
			end
		elseif key == "reinforce" then
			if KR_GAME == "kr3" then
				return { { name = "power_button_icons_0018" }, { name = "power_button_mask_0001" } }
			else
				return { { name = "reinforcements_0001" } }
			end
		elseif key == "hero" then
			local portrait = stats.hero_portrait

			if not portrait and gui and gui.heroes and gui.heroes[1] then
				local hp = gui.heroes[1]

				if type(hp.portrait_image_name) == "string" then
					portrait = hp.portrait_image_name
				end
			end

			if portrait then
				local crop = { 12, 2, 132, 116 }

				return { { name = portrait, crop = crop }, { name = "heroPortrait_0001", crop = crop } }
			end
		end
	end

	if cat.icon then
		return { { name = cat.icon } }
	end

	return nil
end

local function kr_draw_stats_icon(entries, x, y, slot, alpha)
	if not entries then
		return
	end

	local gr = love.graphics

	for _, entry in ipairs(entries) do
		local sp = kr_ui_spriter(entry.name)

		if sp then
			gr.setColor(255, 255, 255, alpha)

			if entry.crop then
				kr_draw_ui_sprite_logical_region(sp, x, y, slot, slot, entry.crop)
			else
				kr_draw_ui_sprite_logical(sp, x, y, slot, slot)
			end
		end
	end
end

local function kr_draw_settlement_panel()
	local gui = kr_active_gui()

	if not gui or not kr_cfg or not kr_cfg.stats_enabled then
		kr_state.settlement_t0 = nil

		return
	end

	local vv = gui.victoryview
	local dv = gui.defeatview
	local visible = (vv and not vv.hidden) or (dv and not dv.hidden)

	if not visible then
		kr_state.settlement_t0 = nil

		return
	end

	local store = gui.game and gui.game.store
	local stats = store and store.kr_stats

	if not stats then
		return
	end

	local cats = {}

	for _, c in pairs(stats.by_cat) do
		if c.damage > 0 or c.kills > 0 then
			cats[#cats + 1] = c
		end
	end

	table.sort(cats, function (a, b)
		if a.damage ~= b.damage then
			return a.damage > b.damage
		end

		if a.kills ~= b.kills then
			return a.kills > b.kills
		end

		return tostring(a.name) < tostring(b.name)
	end)

	local rows = {}

	for i = 1, math.min(#cats, 14) do
		rows[i] = cats[i]
	end

	if #rows == 0 then
		return
	end

	local gr = love.graphics
	local w, h = gr.getDimensions()
	local S = math.max(0.75, math.min(1.4, math.min(w / 1280, h / 720)))
	local panel_w = math.floor(372 * S)
	local pad = math.floor(14 * S)
	local bg_s = panel_w / 698
	local top_h = math.floor(132 * bg_s + 0.5)
	local bot_h = math.floor(47 * bg_s + 0.5)
	local title_cy_rel = math.floor(54 * bg_s + 0.5)
	local content_top_rel = top_h - math.floor(4 * bg_s + 0.5)
	local headrow_h = math.floor(24 * S)
	local row_h = math.floor(48 * S)
	local bottom_pad = math.floor(12 * S)
	local max_h = math.floor(h * 0.76)
	local fixed_h = content_top_rel + headrow_h + bottom_pad + bot_h
	local avail_rows = max_h - fixed_h

	if row_h * #rows > avail_rows then
		row_h = math.max(math.floor(16 * S), math.floor(avail_rows / #rows))
	end

	local panel_h = content_top_rel + headrow_h + #rows * row_h + bottom_pad + bot_h
	local panel_x = w - panel_w - math.floor(22 * S)
	local panel_y = math.max(math.floor(14 * S), math.floor((h - panel_h) / 2 + 16 * S))
	local center_x = w / 2
	local dialog_half_w = math.floor(((vv and vv.size and vv.size.x or 469) * (gui.gui_scale or 1)) / 2)

	if panel_x < center_x + dialog_half_w + 8 then
		local left_x = center_x - dialog_half_w - panel_w - 12

		if left_x >= 8 then
			panel_x = left_x
		end
	end

	if not kr_state.settlement_t0 then
		kr_state.settlement_t0 = kr_state.anim_time
	end

	local fade = math.min(1, (kr_state.anim_time - kr_state.settlement_t0) / 0.35)
	local alpha = math.floor(255 * fade + 0.5)

	if alpha <= 0 then
		return
	end

	local cr, cg, cb, ca = gr.getColor()
	local old_font = gr.getFont()

	gr.origin()
	gr.setColor(0, 0, 0, math.floor(110 * fade))
	gr.rectangle("fill", panel_x + 4, panel_y + 5, panel_w, panel_h, 10, 10, 6)
	kr_draw_options_bg(panel_x, panel_y, panel_w, panel_h, alpha)
	gr.setColor(255, 255, 255, alpha)

	local title_font = kr_font("h", math.floor(21 * S))
	local head_font = kr_font("h", math.floor(13 * S))
	local row_font = kr_font("h", math.floor(15 * S))
	local head_th = head_font:getHeight()
	local row_th = row_font:getHeight()

	kr_print_shadow_center(kr_t("战绩统计", "Battle Stats"), panel_x + pad, panel_y + title_cy_rel, panel_w - 2 * pad, title_font, kr_style_title, alpha)

	local icon_slot = math.min(math.floor(42 * S), row_h - math.floor(4 * S))

	if icon_slot < 12 then
		icon_slot = 12
	end

	local icon_x = panel_x + pad
	local name_x = panel_x + pad + icon_slot + math.floor(8 * S)
	local kills_right = panel_x + panel_w - pad - math.floor(84 * S)
	local dmg_right = panel_x + panel_w - pad
	local head_y = panel_y + content_top_rel + math.floor((headrow_h - head_th) / 2)
	local hdr_cat = kr_t("类别", "Category")
	local hdr_kills = kr_t("击杀", "Kills")
	local hdr_dmg = kr_t("伤害", "Damage")

	kr_print_shadow(hdr_cat, name_x, head_y, head_font, { 226, 210, 162 }, alpha)
	kr_print_shadow(hdr_kills, kills_right - head_font:getWidth(hdr_kills), head_y, head_font, { 226, 210, 162 }, alpha)
	kr_print_shadow(hdr_dmg, dmg_right - head_font:getWidth(hdr_dmg), head_y, head_font, { 226, 210, 162 }, alpha)

	local div_y = panel_y + content_top_rel + headrow_h - 1

	gr.setColor(0, 0, 0, math.floor(80 * fade))
	gr.rectangle("fill", panel_x + pad, div_y, panel_w - 2 * pad, 1)
	gr.setColor(255, 228, 176, math.floor(28 * fade))
	gr.rectangle("fill", panel_x + pad, div_y + 1, panel_w - 2 * pad, 1)

	local max_name_w = kills_right - head_font:getWidth(hdr_kills) - name_x - 14
	local row_y0 = panel_y + content_top_rel + headrow_h

	for i, c in ipairs(rows) do
		local ry = row_y0 + (i - 1) * row_h

		if i % 2 == 1 then
			gr.setColor(255, 245, 220, math.floor(12 * fade))
			gr.rectangle("fill", panel_x + pad - 4, ry + 1, panel_w - 2 * pad + 8, row_h - 2, 4, 4, 4)
		end

		local ty = ry + math.floor((row_h - row_th) / 2)
		local top = i == 1
		local entries = kr_stats_icon_entries(c, stats, gui)

		if entries then
			kr_draw_stats_icon(entries, icon_x, ry + math.floor((row_h - icon_slot) / 2), icon_slot, alpha)
		end

		local name_col = top and kr_style_gold or { 233, 233, 178 }
		local name = kr_truncate_text(row_font, tostring(c.name or c.key or "?"), max_name_w)

		kr_print_shadow(name, name_x, ty, row_font, name_col, alpha)

		gr.setFont(row_font)

		local ks = tostring(c.kills or 0)
		local ds = kr_fmt_int(c.damage)

		gr.setColor(18, 12, 7, math.floor(alpha * 0.82))
		gr.print(ks, kills_right - row_font:getWidth(ks) + 1.2, ty + 1.5)
		gr.print(ds, dmg_right - row_font:getWidth(ds) + 1.2, ty + 1.5)
		gr.setColor(246, 236, 206, alpha)
		gr.print(ks, kills_right - row_font:getWidth(ks), ty)
		gr.setColor(255, 226, 150, alpha)
		gr.print(ds, dmg_right - row_font:getWidth(ds), ty)
	end

	gr.setColor(cr, cg, cb, ca)

	if old_font then
		gr.setFont(old_font)
	end
end

-- ---------- hooks & installation ----------
local function kr_wrap_update_class(cls, fn)
	if type(cls) ~= "table" or type(cls.update) ~= "function" or cls._kr_cd_wrapped then
		return
	end

	cls._kr_cd_wrapped = true

	local orig = cls.update

	cls.update = function (self, dt)
		orig(self, dt)

		if kr_cfg then
			local ok, err = pcall(fn, self)

			if not ok then
				log.error("kr120fps: update hook failed: %s", tostring(err))
			end
		end
	end
end

local function kr_make_adv_button()
	local label = kr_t("高级设置", "Advanced")
	local b = GGOptionsButton:new(label)

	function b.on_click(this, button, x, y)
		kr_play_click()
		kr_open_advanced_settings()
	end

	return b
end

local function kr_install_pause_button()
	local cls = rawget(_G, "PauseView")

	if type(cls) ~= "table" or type(cls.initialize) ~= "function" or cls._kr_adv_patched then
		return
	end

	cls._kr_adv_patched = true

	local orig = cls.initialize

	function cls:initialize(...)
		orig(self, ...)

		local ok, err = pcall(function ()
			local sz = self.size or {
				x = 512,
				y = 405.333
			}
			local btns = {}

			for _, c in ipairs(self.children or {}) do
				if c.class and c.class.name == "GGOptionsButton" then
					btns[#btns + 1] = c
				end
			end

			if #btns >= 3 then
				local bw = btns[1].size.x
				local gap = 26
				local total = bw * 2 + gap
				local left = math.floor((sz.x - total) / 2)
				local cx1 = left + bw / 2
				local cx2 = sz.x - left - bw / 2
				local y2 = btns[1].pos.y
				local y1 = y2 - 61

				btns[1].pos = kr_v(cx1, y1)
				btns[2].pos = kr_v(cx2, y1)
				btns[3].pos = kr_v(cx1, y2)

				local b = kr_make_adv_button()

				b.pos = kr_v(cx2, y2)
				self:add_child(b)
				self.kr_adv_button = b
			else
				local b = kr_make_adv_button()

				b.pos = kr_v(sz.x / 2, sz.y - 68)
				self:add_child(b)
				self.kr_adv_button = b
			end
		end)

		if not ok then
			log.error("kr120fps: pause button hook failed: %s", tostring(err))
		end
	end
end

local function kr_install_map_options_button()
	local cls = rawget(_G, "OptionsView")

	if type(cls) ~= "table" or type(cls.initialize) ~= "function" or cls._kr_adv_patched then
		return
	end

	cls._kr_adv_patched = true

	local orig = cls.initialize

	function cls:initialize(...)
		orig(self, ...)

		local ok, err = pcall(function ()
			local back = self.back

			if not back then
				return
			end

			local btns = {}

			for _, c in ipairs(back.children or {}) do
				if c.class and c.class.name == "GGOptionsButton" then
					btns[#btns + 1] = c
				end
			end

			if #btns >= 2 then
				local bw = btns[1].size.x
				local gap = 24
				local total = bw * 3 + gap * 2
				local left = math.floor((back.size.x - total) / 2)
				local y = btns[1].pos.y
				local ay = btns[1].anchor.y or btns[1].size.y / 2

				btns[1].anchor.x = 0
				btns[1].anchor.y = ay
				btns[1].pos = kr_v(left, y)
				btns[2].anchor.x = 0
				btns[2].anchor.y = ay
				btns[2].pos = kr_v(left + 2 * (bw + gap), y)

				local b = kr_make_adv_button()

				b.anchor.x = 0
				b.anchor.y = ay
				b.pos = kr_v(left + bw + gap, y)
				back:add_child(b)
				self.kr_adv_button = b
			else
				local b = kr_make_adv_button()

				b.anchor.x = 0
				b.anchor.y = b.size.y / 2
				b.pos = kr_v(math.floor((back.size.x - b.size.x) / 2), back.size.y - 78)
				back:add_child(b)
				self.kr_adv_button = b
			end
		end)

		if not ok then
			log.error("kr120fps: map options hook failed: %s", tostring(err))
		end
	end
end

local function kr_on_gui_init(gui)
	kr_ensure_config()
	kr_state.gui = gui
	kr_state.settlement_t0 = nil

	local store = gui.game and gui.game.store

	if store then
		kr_stats_reset(store)
	end

	pcall(kr_attach_buttons, gui)
	pcall(kr_attach_timer, gui)
	kr_apply_keybinds(gui)

	if gui.game and gui.game.store then
		gui.game.store.kr_speed_mode = "normal"
		kr_apply_speed_value(gui)
		kr_refresh_speed_buttons(gui)
	end
end

local function kr_install_patch()
	if kr_state.patch_hooked then
		return
	end

	kr_ensure_config()

	pcall(function ()
		require("screen_map")
	end)

	local ok, gg = pcall(require, "game_gui")

	if not ok or type(gg) ~= "table" then
		log.error("kr120fps: failed to load game_gui: %s", tostring(gg))

		return
	end

	kr_state.patch_hooked = true

	local orig_init = gg.init

	function gg:init(...)
		orig_init(self, ...)

		local ok2, err = pcall(kr_on_gui_init, self)

		if not ok2 then
			log.error("kr120fps: gui init hook failed: %s", tostring(err))
		end
	end

	local orig_update = gg.update

	function gg:update(dt)
		orig_update(self, dt)

		local ok2, err = pcall(kr_gui_update, self, dt)

		if not ok2 then
			log.error("kr120fps: gui update hook failed: %s", tostring(err))
		end
	end

	local orig_keypressed = gg.keypressed

	function gg:keypressed(key, isrepeat)
		if not isrepeat and kr_cfg and self.game then
			local kmap = kr_cfg.keys

			if kmap.hide_ui and kmap.hide_ui ~= "escape" and key == kmap.hide_ui then
				if self.manual_gui_hide then
					pcall(function ()
						self:show()
					end)
				else
					pcall(function ()
						self:hide()
					end)
				end

				return
			end
		end

		if not isrepeat and kr_cfg and self.game and not self.keys_disabled then
			local kmap = kr_cfg.keys
			local handled = false

			if key == kmap.toggle_fast then
				kr_toggle_speed_mode(self, "fast")
				handled = true
			elseif key == kmap.toggle_slow then
				kr_toggle_speed_mode(self, "slow")
				handled = true
			elseif key == kmap.toggle_timer then
				kr_cfg.timer_enabled = not kr_cfg.timer_enabled
				kr_play_click()
				kr_on_config_changed(false)
				handled = true
			end

			if handled then
				return
			end

			local orig_key = key
			local kmap2 = kr_cfg.keys

			local function remap(cfg_key, orig_name)
				if cfg_key and cfg_key ~= orig_name then
					if orig_key == cfg_key then
						orig_key = orig_name
					elseif orig_key == orig_name then
						orig_key = nil
					end
				end
			end

			remap(kmap2.command, "space")
			remap(kmap2.pause, "escape")
			remap(kmap2.wave_enter, "return")

			if not orig_key then
				return
			end

			return orig_keypressed(self, orig_key, isrepeat)
		end

		return orig_keypressed(self, key, isrepeat)
	end

	pcall(kr_install_pause_button)
	pcall(kr_install_map_options_button)
	kr_wrap_update_class(rawget(_G, "PowerButton"), kr_update_power_countdown)
	kr_wrap_update_class(rawget(_G, "HeroPortrait"), kr_update_hero_countdown)
	pcall(kr_install_stats_hook)
end

local function kr_update_anim(dt)
	kr_state.anim_time = kr_state.anim_time + (dt or 0)
end

local function kr_draw_overlays()
	love.graphics.origin()
	love.graphics.setColor(255, 255, 255, 255)
	love.graphics.setLineWidth(1)

	local ok, err = pcall(kr_draw_settlement_panel)

	if not ok then
		log.error("kr120fps: settlement draw failed: %s", tostring(err))
	end
end

local function kr_draw_modal_overlay()
	if not kr_state.adv.open then
		return
	end

	love.graphics.origin()
	love.graphics.setColor(255, 255, 255, 255)
	love.graphics.setLineWidth(1)

	local ok, err = pcall(kr_draw_advanced_modal)

	if not ok then
		log.error("kr120fps: modal draw failed: %s", tostring(err))
	end
end

_G.kr_open_advanced_settings = kr_open_advanced_settings
_G.kr_close_advanced_settings = kr_close_advanced_settings


local function load_director()
	love.window.setMode(main.params.width, main.params.height, {
		centered = false,
		fullscreen = main.params.fullscreen,
		fullscreentype = main.params.fullscreentype,
		vsync = main.params.vsync,
		msaa = main.params.msaa,
		highdpi = main.params.highdpi
	})

	local aw, ah = love.graphics.getDimensions()

	if aw and ah and (aw ~= main.params.width or ah ~= main.params.height) then
		log.debug("patching width/height from %s,%s, to %s,%s dpi scale:%s", main.params.width, main.params.height, aw, ah, love.window.getPixelScale())

		main.params.height = ah
		main.params.width = aw
	end

	if main.params.wpos then
		local x, y = unpack(main.params.wpos)

		love.window.setPosition(x or 1, y or 1)
	end

	local director = require("director")

	kr_install_patch()
	director:init(main.params)

	main.handler = director
end

local function load_app_settings()
	local I = require("klove.image_db")
	local settings = require("screen_settings")
	local w = 400
	local h = 500

	for _, t in pairs(settings.required_textures) do
		I:load_atlas(1, KR_PATH_ASSETS_GAME_TARGET .. "/images/fullhd", t)
	end

	local function done_cb()
		storage:save_settings(main.params)
		MU.apply_params(main.params, KR_GAME, KR_TARGET, KR_PLATFORM)

		main.handler = nil

		for _, t in pairs(settings.required_textures) do
			I:unload_atlas(t, 1)
		end

		load_director()
	end

	settings:init(w, h, main.params, done_cb)

	main.handler = settings

	if KR_PLATFORM == "uwp" then
		local ow = w
		w = 800
		settings.window.origin.x = (w - ow) / 2
	end

	love.window.setMode(w, h, {
		centered = true,
		vsync = false
	})
end

function love.load(arg)
	love.filesystem.setIdentity(version.identity)
	kr_ensure_config()

	if love.filesystem.isFused() and not love.filesystem.exists(KR_PATH_ALL_TARGET) then
		log.info("")
		log.info("mounting asset files...")
		log.debug("mounting base_dir")

		if not love.filesystem.mount(base_dir, "/", true) then
			log.error("error mounting assets base_dir: %s", base_dir)

			return
		end

		for _, n in pairs({
			KR_PATH_ALL_TARGET,
			KR_PATH_GAME_TARGET
		}) do
			local fn = string.format("%s.dat", n)
			local dn = string.format("%s", n)

			log.debug("mounting %s -> %s", fn, dn)

			if not love.filesystem.mount(fn, dn, true) then
				log.error("error mounting assets file: %s", fn)

				return
			end
		end
	end

	main.params = storage:load_settings()

	MU.basic_init()

	if DEBUG and love.filesystem.isFile(KR_PATH_ROOT .. "args.lua") then
		if KR_TARGET == "desktop" then
			print("WARNING: Appending parameters from args.lua with command line args.")

			arg = table.append(arg, require("args"), true)
		else
			print("WARNING: Reading parameters from args.lua. Overrides all cmdline arguments")

			arg = require("args")
		end
	end

	MU.parse_args(arg, main.params)
	MU.default_params(main.params, KR_GAME, KR_TARGET, KR_PLATFORM)
	MU.apply_params(main.params, KR_GAME, KR_TARGET, KR_PLATFORM)

	if main.params.log_level then
		log.level = tonumber(main.params.log_level)
	end

	main.log_output = MU.redirect_output(main.params)

	if main.log_output then
		log.error(MU.get_version_info(version))
		log.error(MU.get_graphics_features())
	end

	MU.start_debugger(main.params)

	if DEBUG then
		log.info(MU.get_debug_info(main.params))
	end

	local font_paths = {}

	if not KR_PATH_ASSETS_ALL_FALLBACK then
		font_paths = {
			{
				path = KR_PATH_ASSETS_ALL_TARGET
			}
		}
	end

	for _, v in pairs(font_paths) do
		local p = v.path .. "/fonts"

		if love.filesystem.exists(p .. "/ObelixPro.ttf") then
			F:init(p)
			F:load()
		end
	end

	main:set_locale(main.params.locale)
	love.window.setTitle(_("GAME_TITLE_" .. string.upper(KR_GAME)))

	local icon = KR_PATH_ASSETS_GAME_TARGET .. "/icons/icon256.png"

	if love.filesystem.isFile(icon) then
		love.window.setIcon(love.image.newImageData(icon))
	end

	if not main.params.skip_settings_dialog then
		load_app_settings()
	else
		load_director()
	end

	MU.apply_colorspace(main.params, KR_GAME, KR_TARGET, KR_PLATFORM)

	if main.params.profiler then
		main.profiler = require("klove.profiler")
	end

	if main.params.draw_stats then
		log.error("---- LOADING DRAW STATS ----")

		main.draw_stats = require("klove.draw_stats")
		main.draw_stats_displayed = true

		main.draw_stats:init(main.params.width, main.params.height)
	end

	if DEBUG then
		require("debug_tools")

		if main.params.localuser then
			log.error("---- LOADING LOCALUSER -----")
			require("localuser")
		end
	end

	if main.params.custom_script then
		log.error("---- LOADING CUSTOM SCRIPT %s ----", main.params.custom_script)
		require(main.params.custom_script)

		if custom_script.init then
			custom_script:init()
		end
	end

	if KR_PLATFORM == "ios" then
		local ffi = require("ffi")

		ffi.cdef(" void kr_init_ios(); ")
		ffi.C.kr_init_ios()
	end
end

function love.update(dt)
	if DEBUG and not main.params.debug and main.params.repl then
		repl_t()
	end

	storage:update(dt)
	main.handler:update(dt)
	kr_update_anim(dt)

	if DEBUG and main.params.localuser and localuser_update then
		localuser_update(dt)
	end

	if custom_script and custom_script.update then
		custom_script:update(dt)
	end
end

function love.draw()
	main.handler:draw()
	kr_draw_overlays()

	if main.profiler and main.profiler_displayed then
		main.profiler.draw(main.params.width, main.params.height, F:f("DroidSansMono", 14))
	end

	if main.draw_stats and main.draw_stats_displayed then
		main.draw_stats:draw(main.params.width, main.params.height)
	end

	kr_draw_modal_overlay()
end

function love.keypressed(key, scancode, isrepeat)
	if kr_state.adv.open then
		kr_adv_key(key, isrepeat)
		return
	end

	if main.profiler then
		if key == "f1" then
			main.profiler.start()
		elseif key == "f2" then
			main.profiler.stop()
		elseif key == "f3" then
			main.profiler_displayed = not main.profiler_displayed
		elseif key == "f4" then
			main.profiler.flag_l2_shown = not main.profiler.flag_l2_shown
			main.profiler.flag_dirty = true
		end
	end

	if main.draw_stats and key == "f" then
		main.draw_stats_displayed = not main.draw_stats_displayed
	end

	if custom_script and custom_script.keypressed then
		custom_script:keypressed(key, isrepeat)
	end

	main.handler:keypressed(key, isrepeat)
end

function love.keyreleased(key, scancode)
	if kr_state.adv.open then
		return
	end

	main.handler:keyreleased(key)
end

function love.textinput(t)
	if kr_state.adv.open then
		return
	end

	if main.handler.textinput then
		main.handler:textinput(t)
	end
end

function love.mousepressed(x, y, button, istouch)
	if kr_state.adv.open then
		kr_adv_mousepressed(x, y, button)
		return
	end

	if custom_script and custom_script.mousepressed then
		custom_script:mousepressed(x, y, button, istouch)
	end

	main.handler:mousepressed(x, y, button, istouch)
end

function love.mousereleased(x, y, button, istouch)
	if kr_state.adv.open then
		return
	end

	main.handler:mousereleased(x, y, button, istouch)
end

function love.wheelmoved(dx, dy)
	if kr_state.adv.open then
		return
	end

	if main.handler.wheelmoved then
		main.handler:wheelmoved(dx, dy, button)
	end
end

function love.touchpressed(id, x, y, dx, dy, pressure)
	if main.handler.touchpressed then
		main.handler:touchpressed(id, x, y, dx, dy, pressure)
	end
end

function love.touchreleased(id, x, y, dx, dy, pressure)
	if main.handler.touchreleased then
		main.handler:touchreleased(id, x, y, dx, dy, pressure)
	end
end

function love.touchmoved(id, x, y, dx, dy, pressure)
	if main.handler.touchmoved then
		main.handler:touchmoved(id, x, y, dx, dy, pressure)
	end
end

function love.gamepadaxis(joystick, axis, value)
	if main.handler.gamepadaxis then
		main.handler:gamepadaxis(joystick, axis, value)
	end
end

function love.gamepadpressed(joystick, button)
	if custom_script and custom_script.gamepadpressed then
		custom_script:gamepadpressed(joystick, button)
	end

	if main.handler.gamepadpressed then
		main.handler:gamepadpressed(joystick, button)
	end
end

function love.gamepadreleased(joystick, button)
	if main.handler.gamepadreleased then
		main.handler:gamepadreleased(joystick, button)
	end
end

function love.joystickpressed(joystick, button)
	if main.handler.joystickpressed then
		main.handler:joystickpressed(joystick, button)
	end
end

function love.joystickreleased(joystick, button)
	if main.handler.joystickreleased then
		main.handler:joystickreleased(joystick, button)
	end
end

function love.joystickadded(joystick)
	if main.handler.joystickadded then
		main.handler:joystickadded(joystick)
	end
end

function love.joystickremoved(joystick)
	if main.handler.joystickremoved then
		main.handler:joystickremoved(joystick)
	end
end

function love.resize(w, h)
	if main.handler.resize then
		main.handler:resize(w, h)
	end
end

function love.focus(focus)
	if main.handler.focus then
		main.handler:focus(focus)
	end
end

function love.run()
	if love.math then
		love.math.setRandomSeed(os.time())

		for i = 1, 3 do
			love.math.random()
		end
	end

	if love.load then
		love.load(arg)
	end

	if love.timer then
		love.timer.step()
	end

	local dt = 0
	local starti, updatei, updatef, presi, presf, drawi, drawf = nil
	local sleep_delay = KR_PLATFORM == "xbox" and 0 or 0.001
	local nx = love.nx
	local nx_on = nil
	local frame_limited = false

	local function kr_precise_wait(target_ts)
		while true do
			local remain = target_ts - love.timer.getTime()

			if remain <= 0 then
				break
			end

			if remain > 0.0025 then
				love.timer.sleep(remain - 0.0015)
			end
		end
	end

	while true do
		if love.timer then
			starti = love.timer.getTime()
		end

		if main.profiler and nx and nx.isProfiling() then
			nx_on = true
		end

		if nx_on then
			nx.profilerHeartbeat()
		end

		if love.event then
			love.event.pump()

			for e, a, b, c, d in love.event.poll() do
				if e == "quit" and (not love.quit or not love.quit()) then
					return
				end

				love.handlers[e](a, b, c, d)
			end
		end

		if love.timer then
			love.timer.step()

			dt = love.timer.getDelta()
		end

		if main.draw_stats then
			updatei = love.timer.getTime()
		end

		if nx_on then
			nx.profilerEnterCodeBlock("update")
		end

		if love.update then
			love.update(dt)
		end

		if nx_on then
			nx.profilerExitCodeBlock("update")
		end

		if main.draw_stats then
			updatef = love.timer.getTime()

			main.draw_stats:update_lap(dt, updatei, updatef)
		end

		if love.window and love.graphics and love.window.isCreated() and love.graphics.isActive() then
			if nx_on then
				nx.profilerEnterCodeBlock("clear")
			end

			love.graphics.clear()
			love.graphics.origin()

			if nx_on then
				nx.profilerExitCodeBlock("clear")
			end

			if love.draw then
				if main.draw_stats then
					drawi = love.timer.getTime()
				end

				if nx_on then
					nx.profilerEnterCodeBlock("draw")
				end

				love.draw()

				if nx_on then
					nx.profilerExitCodeBlock("draw")
				end

				if main.draw_stats then
					drawf = love.timer.getTime()

					main.draw_stats:draw_lap(drawi, drawf)
				end
			end

			collectgarbage("step")

			if main.draw_stats then
				presi = love.timer.getTime()
			end

			if nx_on then
				nx.profilerEnterCodeBlock("present")
			end

			love.graphics.present()

			if nx_on then
				nx.profilerExitCodeBlock("present")
			end

			if main.draw_stats then
				presf = love.timer.getTime()

				main.draw_stats:present_lap(presi, presf)
			end

			local limit_fps = main.handler and main.handler.active_item and main.handler.active_item.limit_fps

			if limit_fps and limit_fps > 0 then
				if nx_on then
					nx.profilerEnterCodeBlock("limit_fps")
				end

				kr_precise_wait(starti + 1 / limit_fps)

				if nx_on then
					nx.profilerExitCodeBlock("limit_fps")
				end

				frame_limited = true
			else
				frame_limited = false
			end
		end

		if love.timer and sleep_delay > 0 and not frame_limited then
			love.timer.sleep(sleep_delay)
		end

		if KR_OS == "GDK Xbox" then
			while love.graphics and not love.graphics.isActive() do
				log.info("suspended ...")
				love.timer.sleep(0.1)
			end
		end
	end
end

function love.quit()
	log.info("Quitting...")
	close_log()
end

local function get_error_stack(msg, layer)
	return debug.traceback("Error: " .. tostring(msg), 1 + (layer or 1)):gsub("\n[^\n]+$", "")
end

local function crash_report(str)
	if KR_PLATFORM == "android" then
		local jnia = require("jni_android")

		jnia.crashlytics_log_and_crash(str)
	elseif KR_PLATFORM == "ios" then
		local PS = require("platform_services")

		if PS.services.analytics then
			PS.services.analytics:log_and_crash(str)
		end
	end
end

function love.errhand(msg)
	local last_log_msg = log.last_log_msgs and table.concat(log.last_log_msgs, "")
	msg = tostring(msg)
	local stack_msg = get_error_stack(msg, 2)
	stack_msg = (stack_msg or "") .. "\n" .. last_log_msg

	print(stack_msg)
	log.error(stack_msg)
	close_log()
	pcall(crash_report, stack_msg)

	if not love.window or not love.graphics or not love.event then
		return
	end

	if not love.graphics.isCreated() or not love.window.isOpen() then
		local success, status = pcall(love.window.setMode, 800, 600)

		if not success or not status then
			return
		end
	end

	if love.mouse then
		love.mouse.setVisible(true)
		love.mouse.setGrabbed(false)
		love.mouse.setRelativeMode(false)

		if love.mouse.hasCursor() then
			love.mouse.setCursor()
		end
	end

	if love.joystick then
		for i, v in ipairs(love.joystick.getJoysticks()) do
			v:setVibration()
		end
	end

	if love.audio then
		love.audio.stop()
	end

	love.graphics.reset()

	local font = love.graphics.setNewFont(math.floor(love.window.toPixels(15)))

	love.graphics.setBackgroundColor(89, 157, 220)
	love.graphics.setColor(255, 255, 255, 255)

	local trace = debug.traceback()

	love.graphics.clear(love.graphics.getBackgroundColor())
	love.graphics.origin()

	local err = {}

	table.insert(err, "Error\n")
	table.insert(err, msg .. "\n\n")

	for l in string.gmatch(trace, "(.-)\n") do
		if not string.match(l, "boot.lua") then
			l = string.gsub(l, "stack traceback:", "Traceback\n")

			table.insert(err, l)
		end
	end

	if love.nx then
		table.insert(err, "\n\nFree memory:" .. love.nx.allocGetTotalFreeSize() .. "\n")
	end

	table.insert(err, [[


Last error msgs
]])
	table.insert(err, last_log_msg)

	local p = table.concat(err, "\n")
	p = string.gsub(p, "\t", "")
	p = string.gsub(p, "%[string \"(.-)\"%]", "%1")

	local function draw()
		if love.graphics.isActive() then
			local pos = love.window.toPixels(70)

			love.graphics.clear(love.graphics.getBackgroundColor())
			love.graphics.printf(p, pos, pos, love.graphics.getWidth() - pos)
			love.graphics.present()
		end
	end

	while true do
		love.event.pump()

		for e, a, b, c in love.event.poll() do
			if e == "quit" then
				return
			elseif e == "keypressed" and a == "escape" then
				return
			elseif e == "touchpressed" then
				local name = love.window.getTitle()

				if #name == 0 or name == "Untitled" then
					name = "Game"
				end

				local buttons = {
					"OK",
					"Cancel"
				}
				local pressed = love.window.showMessageBox("Quit " .. name .. "?", "", buttons)

				if pressed == 1 then
					return
				end
			end
		end

		draw()

		if love.timer then
			love.timer.sleep(0.1)
		end
	end
end
