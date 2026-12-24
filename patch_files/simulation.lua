local log = require("klua.log"):new("simulation")
local km = require("klua.macros")
simulation = {
	init = function (self, store, systems, active_system_names, tick_length)
		self.store = store
		local d = store
		d.tick_length = tick_length
		d.tick = 0
		d.tick_ts = 0
		d.ts = 0
		d.to = 0
		d.paused = false
		d.step = false
		d.entities = {}
		d.pending_inserts = {}
		d.pending_removals = {}
		d.entity_count = 0
		d.entity_max = 0
		self.systems_on_queue = {}
		self.systems_on_dequeue = {}
		self.systems_on_insert = {}
		self.systems_on_remove = {}
		self.systems_on_update = {}
		local systems_order = {}

		for _, name in pairs(active_system_names) do
			if not systems[name] then
				log.error("System named %s not found", name)
			else
				table.insert(systems_order, systems[name])
			end
		end

		if DEBUG then
			-- Nothing
		end

		for _, s in ipairs(systems_order) do
			if not s then
				log.error("system %s could not be found", s)
			else
				if s.init then
					s:init(self.store)
				end

				if s.on_queue then
					table.insert(self.systems_on_queue, s)
				end

				if s.on_dequeue then
					table.insert(self.systems_on_dequeue, s)
				end

				if s.on_insert then
					table.insert(self.systems_on_insert, s)
				end

				if s.on_remove then
					table.insert(self.systems_on_remove, s)
				end

				if s.on_update then
					table.insert(self.systems_on_update, s)
				end
			end
		end
	end,
	update = function (self, dt)
		local d = self.store

		if d.paused and not d.step then
			return
		end

		local tl = d.tick_length
		local speed = d.speed_mult or 1
		local scaled_dt = dt * speed

		d.dt = dt
		d.ts = d.ts + scaled_dt
		d.to = d.to + scaled_dt

		local ticks = 0
		local max_ticks = d.paused and 1 or (8 * speed)

		while tl < d.to and ticks < max_ticks do
			d.to = d.to - tl

			self:do_tick()

			d.step = false
			ticks = ticks + 1
		end

		if tl < d.to then
			d.to = tl
		elseif d.to < 0 then
			d.to = 0
		end
	end,
	do_tick = function (self)
		local d = self.store
		d.tick = d.tick + 1
		d.tick_ts = d.tick * d.tick_length

		while #d.pending_inserts > 0 do
			local e = table.remove(d.pending_inserts, 1)

			self:insert_entity(e)
		end

		while #d.pending_removals > 0 do
			local e = table.remove(d.pending_removals, 1)

			self:remove_entity(e)
		end

		for _, sys in ipairs(self.systems_on_update) do
			sys:on_update(d.tick_length, d.tick_length * d.tick, d)
		end
	end,
	queue_insert_entity = function (self, e)
		if not e then
			return
		end

		local d = self.store

		for _, sys in ipairs(self.systems_on_queue) do
			sys:on_queue(e, d, true)
		end

		e.pending_removal = nil

		table.insert(d.pending_inserts, e)
	end,
	queue_remove_entity = function (self, e)
		if not e then
			return
		end

		local d = self.store

		if e.pending_removal then
			log.debug("prevented double remove of (%s) %s", e.id, e.template_name)

			return
		end

		for _, sys in ipairs(self.systems_on_queue) do
			sys:on_queue(e, d, false)
		end

		e.pending_removal = true

		table.insert(self.store.pending_removals, e)
	end,
	insert_entity = function (self, e)
		local d = self.store

		for _, sys in ipairs(self.systems_on_insert) do
			if not sys:on_insert(e, d) then
				for _, dqsys in ipairs(self.systems_on_dequeue) do
					dqsys:on_dequeue(e, d, true)
				end

				log.debug("entity %s %s NOT added by sys %s", e.id, e.template_name, sys.name)

				return
			end
		end

		e.pending_removal = nil
		d.entities[e.id] = e
		d.entity_count = d.entity_count + 1
		d.entity_max = d.entity_max <= d.entity_count and d.entity_count or d.entity_max

		log.debug("entity (%s) %s added", e.id, e.template_name)
	end,
	remove_entity = function (self, e)
		local d = self.store

		for _, sys in ipairs(self.systems_on_remove) do
			if not sys:on_remove(e, d) then
				for _, dqsys in ipairs(self.systems_on_dequeue) do
					dqsys:on_dequeue(e, d, false)
				end

				log.debug("entity %s %s NOT removed by sys %s", e.id, e.template_name, sys.name)

				return
			end
		end

		e.pending_removal = nil
		d.entities[e.id] = nil
		d.entity_count = d.entity_count - 1

		log.debug("entity (%s) %s removed", e.id, e.template_name)
	end
}

return simulation
