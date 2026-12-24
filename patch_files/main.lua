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

local kr_speed_hooked = nil
local kr_speed_overlay_cls = nil
local kr_speed_widths = {
	1, 2, 3, 4, 5, 6, 6, 6, 5, 4, 3, 2, 1
}
local kr_speed_palette_normal = {
	{255, 255, 255}, {255, 255, 255}, {255, 255, 255}, {255, 255, 255}, {255, 255, 255},
	{236, 229, 190},
	{232, 223, 176}, {232, 223, 176}, {232, 223, 176}, {232, 223, 176},
	{213, 205, 161}, {188, 181, 142}, {182, 175, 138}
}
local kr_speed_palette_gold = {
	{255, 249, 196}, {255, 249, 196}, {255, 249, 196}, {254, 246, 184}, {251, 205, 24},
	{251, 203, 13}, {251, 203, 13}, {251, 203, 13}, {251, 203, 13},
	{245, 193, 11}, {222, 150, 6}, {209, 126, 3}, {209, 126, 3}
}

local function kr_speed_overlay_class()
	if kr_speed_overlay_cls then
		return kr_speed_overlay_cls
	end

	local class = require("middleclass")
	local G = love.graphics
	local C = class("KrSpeedIconOverlay", KView)

	function C:initialize(button)
		KView.initialize(self)

		self.button = button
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
		local pal = gold and kr_speed_palette_gold or kr_speed_palette_normal
		local cell = math.min(w / 15, h / 15)
		local ox = x0 + (w - 15 * cell) * 0.5
		local oy = y0 + (h - 15 * cell) * 0.5

		for r = 1, 13 do
			local col = pal[r]

			G.setColor(col[1], col[2], col[3], ca)

			local ww = kr_speed_widths[r] * cell
			local yy = oy + r * cell

			G.rectangle("fill", ox + cell, yy, ww, cell)
			G.rectangle("fill", ox + 8 * cell, yy, ww, cell)
		end

		G.setColor(cr, cg, cb, ca)
	end

	kr_speed_overlay_cls = C

	return C
end

local function kr_speed_attach(gui)
	if not gui or not gui.hud_pause or not gui.game then
		return
	end

	local pause = gui.hud_pause
	local store = gui.game.store
	local V = require("klua.vector")
	local v = V.v
	local S = require("sound_db")

	store.speed_mult = 1

	local speed = KImageView:new("pause_base")
	local sx = pause.scale and pause.scale.x or 1

	if sx == 0 then
		sx = 1
	end

	speed.pos = v(-64 / sx, 0)

	local button = KImageButton:new("pause_btn_0001", "pause_btn_0002", "pause_btn_0002")

	button.anchor = v(button.size.x / 2, 0)
	button.pos = v(speed.size.x / 2, 25)
	speed:add_child(button)

	local Overlay = kr_speed_overlay_class()
	local overlay = Overlay:new(button)

	overlay.pos = v(0, 0)
	button:add_child(overlay)

	local function refresh_image()
		if store.speed_mult == 2 then
			button.default_image_name = "pause_btn_0002"
			button:set_image("pause_btn_0002")
		else
			button.default_image_name = "pause_btn_0001"
			button:set_image("pause_btn_0001")
		end

		button.hover_image_name = "pause_btn_0002"
		button.click_image_name = "pause_btn_0002"
	end

	function button.on_click()
		S:queue("GUIButtonCommon")

		if store.speed_mult == 2 then
			store.speed_mult = 1
		else
			store.speed_mult = 2
		end

		refresh_image()
	end

	pause:add_child(speed)
	gui.hud_speed = speed
	gui.kr_speed_btn = button
	refresh_image()
end

local function kr_install_speed_patch()
	if kr_speed_hooked then
		return
	end

	local ok, gg = pcall(require, "game_gui")

	if not ok or type(gg) ~= "table" then
		log.error("kr_speed: failed to load game_gui: %s", tostring(gg))

		return
	end

	kr_speed_hooked = true

	local orig_init = gg.init

	function gg:init(...)
		orig_init(self, ...)

		local ok2, err = pcall(kr_speed_attach, self)

		if not ok2 then
			log.error("kr_speed: attach failed: %s", tostring(err))
		end
	end
end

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

	kr_install_speed_patch()
	director:init(main.params)

	main.handler = director
end

local function load_app_settings()
	local I = require("klove.image_db")
	local settings = require("screen_settings")
	local w = 400
	local h = 530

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

	if DEBUG and main.params.localuser and localuser_update then
		localuser_update(dt)
	end

	if custom_script and custom_script.update then
		custom_script:update(dt)
	end
end

function love.draw()
	main.handler:draw()

	if main.profiler and main.profiler_displayed then
		main.profiler.draw(main.params.width, main.params.height, F:f("DroidSansMono", 14))
	end

	if main.draw_stats and main.draw_stats_displayed then
		main.draw_stats:draw(main.params.width, main.params.height)
	end
end

function love.keypressed(key, scancode, isrepeat)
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
	main.handler:keyreleased(key)
end

function love.textinput(t)
	if main.handler.textinput then
		main.handler:textinput(t)
	end
end

function love.mousepressed(x, y, button, istouch)
	if custom_script and custom_script.mousepressed then
		custom_script:mousepressed(x, y, button, istouch)
	end

	main.handler:mousepressed(x, y, button, istouch)
end

function love.mousereleased(x, y, button, istouch)
	main.handler:mousereleased(x, y, button, istouch)
end

function love.wheelmoved(dx, dy)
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
