-- Golden Grin keypad practice: shows the code and each attempt's time in chat.
log("[GGC] hook file running")
core:import("CoreMissionScriptElement")

if GGCPractice then
	return
end

GGCPractice = {attempt = 0, code = {}, pending = {}, shown = false}
local S = GGCPractice

local function say(text)
	if managers.chat then
		managers.chat:_receive_message(1, "GGC", text, Color.green)
	end
	log("[GGC] " .. text)
end

local function now()
	return TimerManager:game():time()
end

local function code_text()
	return string.format("%s %s %s  (red green blue)", S.code.red or "?", S.code.green or "?", S.code.blue or "?")
end

-- Point 354 (Jayden 2026-11-28: "when the wrong code is typed on vault keypad can you add some more info to the message
-- and actually tell them what they typed vs what the code was"): the vault keypad's button presses, from its own
-- elements as the keypad runs them. Its buttons are the ElementUnitSequenceTrigger elements "0" and "01" to "09", each
-- waiting for its button unit's interact sequence (kenaz keypad world.mission 100015-100023 and 100026); an
-- ElementCounterOperator carries each of those names too and has no sequence_list, so it is not counted. "clear"
-- (100025) empties the entry, and so do the keypad's re-arm ("rebooted", 100194), a startup and every code result. A
-- locker-room keypad's elements never get here (locker_keypad), and no edited mission of the map has digit-named
-- sequence triggers (the builder checks both).
local KEYPAD_DIGITS = {["0"] = "0", ["01"] = "1", ["02"] = "2", ["03"] = "3", ["04"] = "4", ["05"] = "5", ["06"] = "6",
	["07"] = "7", ["08"] = "8", ["09"] = "9"}

local function note_keypad_entry(name, element)
	local values = element._values
	if values.instance_name ~= nil and values.instance_name ~= "keypad_vault" then
		return
	end
	if KEYPAD_DIGITS[name] and values.sequence_list ~= nil then
		S.typed = S.typed or {}
		if #S.typed < 12 then
			S.typed[#S.typed + 1] = KEYPAD_DIGITS[name]
		end
	elseif name == "clear" or name == "rebooted" or name == "startup" then
		S.typed = {}
	end
end

-- The digits as typed, spaced as the code line spaces them; none seen is said, not left blank.
local function typed_text()
	if S.typed and #S.typed > 0 then
		return table.concat(S.typed, " ")
	end
	return "nothing the map saw"
end

-- The code as an EHI name tracker (the class EHI uses for the IT guy's name on Alesso).
local function show_code_ehi()
	if not (EHI and managers.ehi_tracker) then
		return
	end
	local ok, err = pcall(function()
		local text = string.format("%s %s %s", S.code.red, S.code.green, S.code.blue)
		local trackers = managers.ehi_tracker._trackers
		local existing = trackers and trackers.GGCCode and trackers.GGCCode.tracker
		if existing and existing.SetName then
			existing:SetName(text)
			return
		end
		if EHI.Mission and EHI.Mission.LoadTracker then
			EHI.Mission:LoadTracker("EHINameTracker")
		end
		managers.ehi_tracker:AddTracker({
			id = "GGCCode",
			name = text,
			icons = { EHI.Icons and (EHI.Icons.Code or EHI.Icons.PCHack) },
			double_size = true,
			class = "EHINameTracker"
		})
	end)
	if not ok then
		log("[GGC] EHI code tracker failed: " .. tostring(err))
	end
end

local function note_digit(colour, digit)
	if S.shown then
		return
	end
	S.pending[colour] = digit
	if S.pending.red and S.pending.green and S.pending.blue then
		S.code = S.pending
		S.pending = {}
		S.shown = true
		say("Code: " .. code_text())
		show_code_ehi()
	end
end

-- 2026-11-14 (Jayden: the ceiling at -612 "im literally standing on it"): /pos also names what is
-- straight ahead (up to 3 m), copied from the FWB map's wall finder. Look at a piece, type /pos.
-- Point 311: the ray itself, shared by /pos (300 cm) and /mark (2000 cm): every unit on the view line within reach
-- cm, nearest first, and which slots it tried.
local function hits_ahead(unit, reach)
	local cam = unit:camera()
	local from = cam:position()
	local to = from + cam:rotation():y() * reach
	local ok, hits = pcall(World.raycast_all, World, "ray", from, to, "ignore_unit", unit)
	local how = "all slots"
	if not ok or type(hits) ~= "table" then
		hits = World:raycast_all("ray", from, to, "slot_mask", managers.slot:get_mask("world_geometry"), "ignore_unit", unit) or {}
		how = "world geometry"
	end
	table.sort(hits, function(a, b) return a.distance < b.distance end)
	return hits, how
end

local function ahead(unit)
	local hits, how = hits_ahead(unit, 300)
	local parts = {}
	for i = 1, math.min(#hits, 3) do
		local h = hits[i]
		local ud = alive(h.unit) and h.unit:unit_data()
		local id = ud and ud.unit_id
		-- Jayden 2026-11-14: the ceiling is see-through, so each hit also gives the piece's editor name,
		-- the height it was hit at and where the piece sits: a hit on the floor below cannot pass for the ceiling.
		local where = alive(h.unit) and h.unit:position()
		parts[#parts + 1] = string.format("%s %s slot %d %.0f cm, hit z %.0f, piece at %s",
			(id and id ~= 0) and ("id " .. tostring(id)) or "dynamic", tostring(ud and ud.name_id or "?"),
			alive(h.unit) and h.unit:slot() or -1, h.distance, h.position and h.position.z or 0,
			where and string.format("%.0f %.0f %.0f", where.x, where.y, where.z) or "?")
	end
	return (#parts > 0 and table.concat(parts, "; ") or "nothing within 3 m") .. " (" .. how .. ")"
end

-- "/pos" in chat prints where you stand, which way you face and what is straight ahead.
local function hook_chat()
	if S.chat_hooked or _G.GGCPosHooked or not ChatManager then
		return
	end
	S.chat_hooked = true
	_G.GGCPosHooked = true   -- the standalone "Chat Pos" mod checks this too
	Hooks:PreHook(ChatManager, "send_message", "GGCPractice_pos", function(self, channel_id, sender, message)
		if message ~= "/pos" then
			return
		end
		local unit = managers.player and managers.player:player_unit()
		if unit and alive(unit) then
			local p = unit:position()
			local cam = unit:camera()
			local yaw, pitch, eye = cam:rotation():yaw(), cam:rotation():pitch(), cam:position()
			-- 2026-11-16 (Jayden: exact readings for replaying shots): feet to 1 decimal, the eye (where a shot
			-- starts) and the aim (yaw and pitch) to 2 decimals.
			local text = string.format("pos %.1f %.1f %.1f yaw %.2f pitch %.2f eye %.1f %.1f %.1f",
				p.x, p.y, p.z, yaw, pitch, eye.x, eye.y, eye.z)
			log("[GGC] " .. text)
			say(text)
			local found_ok, found = pcall(ahead, unit)
			say("ahead: " .. (found_ok and found or ("probe failed: " .. tostring(found))))
		end
	end)
end

-- Equipment count straight into the player's equipment data, as the FWB map does for sentries
-- (Jayden confirmed that works). The HUD number may lag until one is placed.
local function refill(equipment, n, label)
	local ok, msg = pcall(function()
		local data = managers.player:equipment_data_by_name(equipment)
		if not data then
			return "no " .. label .. " equipped, nothing to refill"
		end
		for slot in pairs(data.amount) do
			data.amount[slot] = Application:digest_value(n, true)
		end
		return string.format("%s set to %d", label, n)
	end)
	say(ok and msg or (label .. " refill failed: " .. tostring(msg)))
end

-- Point 327 (Jayden 2026-11-23, approved): Jack of All Trades lets the player carry two deployables and switch
-- between them. After every deploy and every switch the ECMs and the sentry guns go back to 99 in
-- whichever slot each sits (no other deployable is touched), written after the game's own count change: PostHooks on
-- PlayerManager:use_selected_equipment (a deploy: its remove_equipment takes one off first),
-- PlayerManager:from_server_equipment_place_result (a sentry placed as a client: it takes one off) and
-- PlayerManager:switch_equipment (it shows the new deployable's count first). The on-screen count is written the way
-- the game writes it, for the deployable on screen only: remove_equipment and add_sentry_gun write the selected
-- one's, and switch_equipment reads the other one's from its data. This map's level only, so another heist keeps the
-- game's own counts. A function this game build lacks is skipped and logged. Log lines only, no chat.
local TOP_UP = {ecm_jammer = true, sentry_gun = true}

local function in_this_level()
	local id = managers.job and managers.job.current_level_id and managers.job:current_level_id()
	return (id or (Global.level_data and Global.level_data.level_id)) == "ggc_keypad"
end

local function top_up_deployables(why)
	if not in_this_level() then
		return
	end
	local ok, msg = pcall(function()
		local pm = managers.player
		local list = pm and pm._equipment and pm._equipment.selections
		if not list then
			return "no deployables list"
		end
		local done = {}
		for index, data in ipairs(list) do
			if TOP_UP[data.equipment] and type(data.amount) == "table" then
				local counts = {}
				for slot in pairs(data.amount) do
					data.amount[slot] = Application:digest_value(99, true)
				end
				for slot = 1, #data.amount do
					counts[slot] = 99
				end
				local screen = ""
				if index == pm._equipment.selected_index and managers.hud then
					if #counts > 1 and managers.hud.set_item_amount_from_string then
						managers.hud:set_item_amount_from_string(index, string.format("%01d|%01d", counts[1], counts[2]), counts)
						screen = ", on screen"
					elseif managers.hud.set_item_amount then
						managers.hud:set_item_amount(index, counts[1])
						screen = ", on screen"
					end
				end
				done[#done + 1] = string.format("%s in slot %d set to %d%s", data.equipment, index, 99, screen)
			end
		end
		return #done > 0 and table.concat(done, ", ") or "no ECM or sentry gun carried"
	end)
	log("[GGC] deployables after " .. why .. ": " .. (ok and msg or ("top-up failed: " .. tostring(msg))))
end

local function hook_deployables()
	if S.deployables_hooked or not PlayerManager then
		return
	end
	S.deployables_hooked = true
	for _, f in ipairs({"use_selected_equipment", "from_server_equipment_place_result", "switch_equipment"}) do
		if type(PlayerManager[f]) == "function" then
			Hooks:PostHook(PlayerManager, f, "GGCPractice_top_up_" .. f, function(self)
				top_up_deployables(f)
			end)
		else
			log("[GGC] deployables: PlayerManager." .. f .. " is not in this game build, skipped")
		end
	end
end
hook_deployables()

-- The ECM button is placed 40 cm in front of where Jayden stood; at load, find the wall's real
-- surface along his facing and move the button onto it.
local function snap_ecm_button()
	local ok, err = pcall(function()
		local u = managers.worlddefinition:get_unit(104508)
		local from = Vector3(34, 3082, -299) + Vector3(0, 0, 130)
		local dir = Vector3(-math.sin(33), math.cos(33), 0)
		local hit = World:raycast("ray", from, from + dir * 200, "slot_mask", managers.slot:get_mask("world_geometry"))
		if alive(u) and hit then
			u:set_position(hit.position + hit.normal * 2)
			say(string.format("ECM button on the wall, %.0f cm from where you stood.", hit.distance))
		end
	end)
	if not ok then
		log("[GGC] ECM button snap failed: " .. tostring(err))
	end
end

-- Health immunity (Jayden 2026-11-14): the player's own invulnerable flag, which every damage
-- type checks, falls included (playerdamage.lua). Never set_god_mode: that also sets
-- Global.god_mode, which every later player reads at spawn, so it would carry into real heists.
local function immune()
	if S.hold_immunity and now() - S.hold_immunity < 10 then
		return -- the down drill holds the flag off through its down and revive, and puts it back itself
	end
	if S.c4_open then
		return -- point 331c: a floor's C4 is armed; the flag stays off until the next locker-room TP press or the return from custody
	end
	local unit = managers.player and managers.player:player_unit()
	local dmg = unit and alive(unit) and unit:character_damage()
	if not (dmg and dmg.set_invulnerable) or dmg._invulnerable then
		return
	end
	dmg:set_invulnerable(true)
	say("Health immunity on.")
end

-- Infinite Bullet Storm (Jayden 2026-11-03): re-apply the skill's temporary no-ammo-cost
-- effect at the aced level every 10 s, independent of the player's own skills.
-- Bullet Storm is a "temporary property", not a temporary upgrade (2026-11-03: EHI and
-- VanillaHUD both hook PlayerManager:add_to_temporary_property("bullet_storm", time); the
-- aced skill gives 20 s). Give 20 s every 10 s.
local function bulletstorm()
	local ok, err = pcall(function()
		-- 2026-11-07: with no value the property had none, so the HUD showed Bullet Storm while
		-- the gun still used ammo (Jayden ran dry on FWB, same code), and every second call
		-- errored (temporarypropertymanager.lua:28). activate sets a fresh 20 s with value 1 each
		-- time: nothing is added, so nothing can error.
		managers.player:activate_temporary_property("bullet_storm", 20, 1)
	end)
	if not ok then
		log("[GGC] Bullet Storm failed: " .. tostring(err))
	end
	if not S.bulletstorm_said then
		S.bulletstorm_said = true
		say(ok and "Infinite Bullet Storm on." or ("Bullet Storm failed: " .. tostring(err)))
	end
	immune()
	DelayedCalls:Add("GGCBulletStorm", 10, bulletstorm)
end

local function reset_timers()
	S.line_t = nil
	S.first_t = nil
	S.drop_t = nil
end

local function on_element(name, element)
	hook_chat()
	immune()
	local colour, digit = name:match("^input_(%a+)_(%d)$")
	if colour then
		note_digit(colour, digit)
	elseif name == "startup" or name:match("^reroll") then
		if name == "startup" or not S.setup_done then
			if not S.setup_done then
				S.setup_done = true
				snap_ecm_button()
				bulletstorm()
				-- The loadout is not there yet at startup ("no ECMs equipped" at 0 s); refill at 5 s.
				DelayedCalls:Add("GGCRefill", 5, function()
					refill("ecm_jammer", 99, "ECMs")
					refill("sentry_gun", 99, "sentry guns")
				end)
			end
			if name == "startup" then
				return
			end
		end
		S.pending = {}
		S.shown = false
	elseif name == "laser_zone_enter" then
		S.line_t = nil
		if S.shown then
			say("Code: " .. code_text())
		end
	elseif name == "laser_zone_exit" then
		S.line_t = now()
	elseif name == "lasers_on" then
		S.drop_t = nil -- a code typed before these lasers go off is not timed from an older lasers-off
		-- 2026-11-16 (Jayden: "everytime i trip lasers and click the tp button ... the lasers show in ehi
		-- but not ingame"): a tripped laser switches itself off with you still on its "inside" list, and
		-- when switched back on it fires "leave" for you, which uses its one trigger and switches it off
		-- again (elementlasertrigger.lua _check_state / _remove_inside). Empty that list first.
		local cleared = 0
		for _, id in ipairs(element and element._values and element._values.elements or {}) do
			local laser = element:get_mission_element(id)
			if laser and type(laser._inside) == "table" then
				cleared = cleared + #laser._inside
				laser._inside = {}
			end
		end
		log(string.format("[GGC] lasers on: cleared %d stale laser entries", cleared))
		say("Lasers on, off in 5 s")
		if managers.ehi_tracker and managers.ehi_tracker.AddTracker then
			local ok, err = pcall(function()
				if managers.ehi_tracker.RemoveTracker then
					managers.ehi_tracker:RemoveTracker("GGCLasers") -- a re-press restarts the countdown
				end
				managers.ehi_tracker:AddTracker({id = "GGCLasers", time = 5})
			end)
			if not ok then
				log("[GGC] EHI tracker failed: " .. tostring(err))
			end
		end
		-- 2026-11-16 (Jayden: trip the lasers, press TP, "the lasers end early"): each press used to
		-- schedule its own mission off 5 later, so an earlier press's off cut a later one
		-- short. One named timer instead: every lasers on restarts it (DelayedCalls replaces by name).
		DelayedCalls:Add("GGCLasersOff", 5, function()
			local off = managers.mission and managers.mission:get_element_by_id(100023)
			if off then
				off:on_executed(managers.player and managers.player:player_unit())
			else
				log("[GGC] lasers off element 100023 not found")
			end
		end)
	elseif name == "lasers_off" then
		S.drop_t = now()
		say("Lasers off")
	elseif name == "button_pressed" then
		-- 2026-11-07 (Jayden: "sometimes i have to press button twice for the lasers to appear"):
		-- log every press and every re-arm, so the next double press shows which press was lost.
		log("[GGC] laser button pressed")
	elseif name == "button_enable" then
		log("[GGC] laser button ready again")
	elseif name == "respawn_pressed" then
		-- Belt and braces: the mission's ElementTeleportPlayer does this too.
		local ok, err = pcall(function()
			managers.player:warp_to(Vector3(222, 18, -498), Rotation(-180, 0, 0))
		end)
		if not ok then
			log("[GGC] warp_to failed: " .. tostring(err))
		end
	elseif name == "reset_pressed" then
		say("Inner door reset")
	elseif name == "shelf_pressed" then
		say("Ammo shelf spawned")
	elseif name == "medic_pressed" then
		say("Medic bag spawned")
	elseif name == "tp_locker03_pressed" then
		-- Jayden 2026-11-24: "CR in 5 seconds. For optimal results change your fps to 30" (his room's rounds at +5 s)
		say("TP: the copy's locker room by your ECM wall (guard_room_03), 50 m up. CR in 5 seconds. For optimal results change your FPS to 30.")
	elseif name == "tp_locker02_pressed" then
		say("TP: the copy's other locker room (guard_room_02), 50 m up. CR in 5 seconds. For optimal results change your FPS to 30.")
	elseif name == "second_wind" then
		-- Same call the "Auto fwb truck prac" mod makes: the aced Second Wind team speed boost.
		local ok, err = pcall(function()
			local session = managers.network and managers.network:session()
			local peer = session and session:local_peer()
			if peer then
				managers.player:activate_synced_temporary_team_upgrade(peer:id(), "temporary", "team_damage_speed_multiplier_received")
			end
		end)
		if ok then
			say("Second Wind")
		else
			log("[GGC] second wind failed: " .. tostring(err))
		end
	elseif name == "keypad_respawn" then
		say("Respawned the keypad, just in case of ECM downtime.")
	elseif name == "laser_tripped" then
		say("LASERS TRIPPED. In a real run that is the alarm.")
	elseif name == "mode_gb0_on" then
		say("Code mode: green and blue always 0. Type just the red digit.")
	elseif name == "mode_b0_on" then
		say("Code mode: blue always 0. Skip the last digit.")
	elseif name == "mode_normal_on" then
		say("Code mode: normal. Every digit random, zeros included.")
	elseif name == "ecm_pressed" then
		-- Same spawn call the game uses when a player deploys an ECM, then a short battery.
		local ok, err = pcall(function()
			local player = managers.player:player_unit()
			local session = managers.network and managers.network:session()
			local peer = session and session:local_peer()
			-- 2026-11-03: four placements removed within 0.01 s; the traceback showed the game's
			-- _check_body finding no attached surface. Use the player deploy's ray rules
			-- (ray_type "equipment_placement"), try walls nearest first, then the floor, and keep
			-- the first ECM the game itself attaches.
			local p = Vector3(34, 3082, -297) + Vector3(0, 0, 60)
			local mask = managers.slot:get_mask("trip_mine_placeables")
			local candidates = {}
			for i = 0, 7 do
				local a = i * 45
				local hit = World:raycast("ray", p, p + Vector3(math.cos(a), math.sin(a), 0) * 600,
					"slot_mask", mask, "ray_type", "equipment_placement")
				if hit and math.abs(hit.normal.z) < 0.3 then
					table.insert(candidates, hit)
				end
			end
			table.sort(candidates, function(a, b) return a.distance < b.distance end)
			local floor = World:raycast("ray", p, p - Vector3(0, 0, 300), "slot_mask", mask, "ray_type", "equipment_placement")
			if floor then
				table.insert(candidates, floor)
			end
			if #candidates == 0 then
				say("ECM: no placeable surface within 6 m of the spot.")
				return
			end
			-- Jayden 2026-11-03: clear every ECM in the level first, the players' own included.
			local removed = 0
			local function remove(u)
				if alive(u) and u:base() and u:base()._force_remove then
					pcall(function() u:base():_force_remove() end)
					removed = removed + 1
				end
			end
			S.ecm_unit = nil
			local jammers = managers.groupai and managers.groupai:state()._ecm_jammers
			if jammers then
				for _, data in pairs(jammers) do
					remove(data.unit)
				end
			else
				for _, u in ipairs(World:find_units_quick("all")) do
					if u:base() and u:base()._battery_life ~= nil then
						remove(u)
					end
				end
			end
			if removed > 0 then
				say(string.format("Cleared %d ECM%s.", removed, removed == 1 and "" or "s"))
			end
			-- 2026-11-03: the game's own attach step left _attached_data empty on every surface
			-- tried (walls and floor), and its _check_body then removed the ECM. Fill that record
			-- from our placement ray, in the shape trip mines and ECMs use (body, its position and
			-- rotation, check index 1 of 3), and let the game's checks run on it.
			-- (One of the installed mods swallows error(), so nothing here relies on it.)
			local used = candidates[1]
			local unit = ECMJammerBase.spawn(used.position, Rotation(used.normal, math.UP), 1, player, peer and peer:id() or 1)
			if not unit then
				say("ECM: the game's spawn returned nothing.")
				return
			end
			local base = unit:base()
			local game_attached = base._attached_data ~= nil and base._attached_data.body ~= nil
			if not game_attached and used.body then
				base._attached_data = {body = used.body, position = used.body:position(), rotation = used.body:rotation(),
					index = 1, max_index = 3}
			end
			-- Five attempts were all deleted by the game's _check_body (it removes an ECM whose
			-- surface it cannot confirm). That only matters if a wall disappears, so switch it
			-- off for this one ECM; battery, jamming and the normal switch-off are untouched.
			base._check_body = function() end
			S.ecm_unit = unit
			-- EHI reads battery_life() when the jammer switches on, so set it BEFORE set_active
			-- (set after, EHI showed 20 s). Set again after, in case activation resets it, and
			-- the map still ends the jammer itself at 5, the way an empty battery does.
			base._max_battery_life = 5
			base._battery_life = 5
			-- EHI reads self:battery_life() at switch-on and showed 7.5 with the fields set to
			-- 5.5, so that function computes something else. Override it for this one jammer.
			local game_battery_life = base.battery_life and base:battery_life()
			base.battery_life = function() return 5 end
			base:set_active(true)
			-- Measured 2026-11-03: switching on resets the battery to about 8 and it counts down
			-- 1/s, so anything written before or during switch-on is lost. Write it one frame
			-- later, and tell EHI's waypoint (which read its own value at switch-on) the same.
			DelayedCalls:Add("GGCECMBattery", 0.05, function()
				pcall(function()
					if alive(unit) then
						unit:base()._battery_life = 5
						if managers.ehi_waypoint and managers.ehi_waypoint.SetTime then
							managers.ehi_waypoint:SetTime(tostring(unit:key()), 5)
						end
					end
				end)
			end)
			-- What the game and EHI each hold, so a mismatch is read, not guessed.
			pcall(function()
				local t = managers.ehi_tracker and managers.ehi_tracker._trackers
				local tr = t and t.ECMJammer and t.ECMJammer.tracker
				say(string.format("ECM check: game battery_life() was %s, fields %s/%s, EHI tracker time %s",
					tostring(game_battery_life), tostring(base._battery_life), tostring(base._max_battery_life),
					tr and tostring(tr._time) or "no ECMJammer tracker"))
			end)
			DelayedCalls:Add("GGCECMStop", 5, function()
				pcall(function()
					if alive(unit) then
						local b = unit:base()
						b._battery_life = 0
						b._battery_empty = true
						if b._jammer_active then
							b:set_active(false)
						end
					end
				end)
			end)
			refill("ecm_jammer", 99, "ECMs")
			refill("sentry_gun", 99, "sentry guns")
			say(string.format("ECM on a %s %.1f m away (attached by %s).",
				math.abs(used.normal.z) < 0.3 and "wall" or "floor", used.distance / 100,
				game_attached and "the game" or "the map"))
			for _, t in ipairs({0.5, 2}) do
				DelayedCalls:Add("GGCECMCheck" .. t, t, function()
					if alive(unit) then
						local b = unit:base()
						say(string.format("ECM at %.1f s: battery %s, max %s, active %s", t,
							tostring(b._battery_life), tostring(b._max_battery_life), tostring(b._jammer_active)))
					else
						say(string.format("The game removed the ECM within %.1f s.", t))
					end
				end)
			end
		end)
		if ok then
			say("ECM spawned, 5 s battery. Place yours at 0.9-0.99 s left.")
		else
			say("ECM spawn failed, see the BLT log")
			log("[GGC] ECM spawn failed: " .. tostring(err))
		end
	elseif name == "add one" then
		S.first_t = S.first_t or now()
	elseif name == "code correct" then
		S.typed = {}
		local t = now()
		S.attempt = S.attempt + 1
		local text = string.format("Attempt %d:", S.attempt)
		if S.drop_t then
			text = text .. string.format(" %.2fs from lasers off,", t - S.drop_t)
		end
		if S.line_t then
			text = text .. string.format(" %.2fs from when you cross lasers,", t - S.line_t)
		end
		if S.first_t then
			text = text .. string.format(" %.2fs from first button", t - S.first_t)
		end
		say(text)
		if S.drop_t then
			-- Jayden 2026-11-14: yellow starts the revive on the hack timer, red starts the C4 pickup the
			-- moment he is up, and the code has to be in before that pickup ends, so the best revive is
			-- the revive length + the pickup length - the time from lasers off to the code.
			local code_t = t - S.drop_t
			-- 2026-11-15 (Jayden): a penalty for ping and blue's reaction time came off the top; 0 s since 2026-12-30.
			local revive = 3 + 4 - code_t - 0
			if revive > 0 then
				say(string.format("this code allows for a %.2fs revive assuming an instant reaction from blue with no ping.", math.floor(revive * 100 + 0.000001) / 100))
			else
				say(string.format("this keypad attempt took %.2fs, too slow for a revive during the hack", code_t))
			end
		end
		reset_timers()
	elseif name == "code wrong" then
		-- Point 354: what was typed, beside the code (a wrong code leaves the code as it was).
		local typed = typed_text()
		S.typed = {}
		say("Wrong code: you typed " .. typed .. ", the code is " .. code_text())
		reset_timers()
	end
end

local base = CoreMissionScriptElement and CoreMissionScriptElement.MissionScriptElement
if not base then
	log("[GGC] MissionScriptElement class not found, no chat output")
	return
end

-- Point 330 (Jayden 2026-11-23, approved): the default map places the vault keypad's instance twice more, on the
-- copy's locker-room gates. Their elements carry the vault keypad's editor names (startup, add one, code correct, code
-- wrong), and on_element's branches for those (the code timer, the attempt and revive lines, the wrong-code line) are
-- the vault keypad's, so an element of a locker-room keypad never reaches on_element. It is known by the instance name
-- the game gives an instance's elements or, without one, by its id inside that placement's in-game id range (100000 +
-- local id % 100000 + 30000 + start_index, as for its units). Empty but for the default map.
local LOCKER_KEYPADS = {{name = "keypad_lr03", first = 196615, last = 196865}, {name = "keypad_lr02", first = 196865, last = 197115},}

local function locker_keypad(element)
	local values = element._values
	local inst, id = values and values.instance_name, element._id
	for _, k in ipairs(LOCKER_KEYPADS) do
		local by
		if inst ~= nil then
			by = inst == k.name and "its instance name"
		elseif type(id) == "number" and k.first <= id and id < k.last then
			by = "its id"
		end
		if by then
			S.locker_logged = S.locker_logged or {}
			if not S.locker_logged[k.name] then
				S.locker_logged[k.name] = true
				log(string.format("[GGC] %s: kept out of on_element, the vault keypad's lines (known by %s; first element %s, id %s)",
					k.name, by, tostring(element._editor_name), tostring(id)))
			end
			return k.name
		end
	end
end

Hooks:PostHook(base, "on_executed", "GGCPractice_on_executed", function(self)
	local name = self._editor_name
	if type(name) == "string" and self._values and self._values.enabled and not locker_keypad(self) then
		note_keypad_entry(name, self)
		on_element(name, self)
	end
end)

-- Point 327: the deployable hooks again at the first mission element, in case PlayerManager was not there at load.
Hooks:PostHook(base, "on_executed", "GGCPractice_deployables_install", function(self)
	hook_deployables()
end)

-- Spawn health (Jayden 2026-12-30): "set the hp to 110 when you spawn in to the map, make it bypass frenzy and frenzy
-- ace if possible". 110 is the HUD and wiki scale, 11 in the game's own units. PlayerDamage:set_health caps health at
-- the max times _max_health_reduction (Frenzy's 30%), so the value is written straight into _health the way set_health
-- stores it, then sent to the other players (_send_set_health), the screen effect (_set_health_effect) and the HUD's
-- health ring (managers.hud:set_player_health, as PlayerDamage itself does after damage; without it the ring stayed full
-- at 110, Jayden 2026-12-30). 1 s after every spawn of the local player in this map, so the loadout's own health setup
-- has run first. Heals after that follow the game's rules.
local SPAWN_HEALTH = 11
local function set_spawn_health()
	local unit = managers.player and managers.player:player_unit()
	local dmg = unit and alive(unit) and unit:character_damage()
	if not (dmg and dmg.get_real_health) then
		log("[GGC] spawn health: no player damage extension, health left as it is")
		return
	end
	local before = dmg:get_real_health()
	dmg._health = Application:digest_value(SPAWN_HEALTH, true)
	if dmg._send_set_health then
		dmg:_send_set_health()
	end
	if dmg._set_health_effect then
		dmg:_set_health_effect()
	end
	if managers.hud and managers.hud.set_player_health then
		managers.hud:set_player_health({
			current = dmg:get_real_health(),
			total = dmg:_max_health(),
			revives = Application:digest_value(dmg._revives, false)
		})
	end
	log(string.format("[GGC] spawn health: %.1f -> %.1f on the HUD scale (max %.1f, Frenzy cap factor %s)",
		before * 10, dmg:get_real_health() * 10, dmg:_max_health() * 10, tostring(dmg._max_health_reduction)))
end
if PlayerManager and type(PlayerManager.spawned_player) == "function" then
	Hooks:PostHook(PlayerManager, "spawned_player", "GGCPractice_spawn_health", function(self, id, unit)
		if id == 1 and unit and alive(unit) and in_this_level() then
			DelayedCalls:Add("GGCPracticeSpawnHealth", 1, function()
				local ok, err = pcall(set_spawn_health)
				if not ok then
					log("[GGC] spawn health failed: " .. tostring(err))
				end
			end)
		end
	end)
end
-- Guitar case to security door (point 346, Jayden 2026-11-27), default map only. The floor button by the map spawn
-- teleports onto the spot next to the chosen guitar case in the copy and puts the player in civilian mode, the real
-- Golden Grin start state; the case shows closed with its gear (the loot) inside, and the copy's security room door
-- closed with its own lockpick on. 2 s after that door opens the same reset runs again. Mission elements do
-- all of it with the real sub-rooms' own sequences; this block prints Subsplits Timer's two lines for it through the
-- mod's own functions, makes sure of the landing spot and civilian mode, and writes to the BLT log only (no GGC line).
do
	-- Where a press or a reset lands: the guitar_teleport element's spot and yaw.
	local STAND = {pos = {2519.2, -6472, 5001.1}, yaw = -109}
	-- Point 346b: the pitch of Jayden's /pos on that spot (GUITAR_PITCH), which the teleport's yaw-only rotation cannot
	-- give; a warp onto the spot within PITCH_WINDOW s of a press or a reset gets it.
	local PITCH = -33.35
	local PITCH_WINDOW = 1
	-- Per drill element, the Subsplits Timer split that marks the same moment on the real heist (its config.lua:
	-- levelId "kenaz" and the real element's id), with its name and correction as read 2026-11-27.
	local SPLITS = {
		guitar_case_opened = {id = 142672, name = "Guitar case", correction = 0},
		guitar_door_opened = {id = 100522, name = "Security door", correction = 0.15},
	}
	local LOGGED = {
		guitar_startup = "guitar drill (point 346): button armed; the gear_case_right_bottom case in the copy closed with its gear inside; the copy's security room door (701465) closed, its lockpick on",
		guitar_button_pressed = "guitar drill button: teleport next to the gear_case_right_bottom case, civilian mode, the case closed with its gear inside, the door closed and lockpickable",
		guitar_case_opened = "guitar drill: the case opened, its gear shown and takeable in civilian mode",
		guitar_gear_taken = "guitar drill: the gear taken, mask_off as in the real heist; mask up to pick the door",
		guitar_door_opened = "guitar drill: the security room door opened (done_opened), the reset in 2 s",
		guitar_reset = "guitar drill: reset 2 s after the door opened, back next to the case in civilian mode, the case and the door as at a press",
	}

	local function report(what, ok, msg)
		log("[GGC] " .. what .. ": " .. (ok and tostring(msg) or ("failed: " .. tostring(msg))))
	end

	-- Point 351 (Jayden 2026-11-28, "351 yes"): the copy's security room door lockpicks in GD_PICK s flat, whatever the
	-- skills. BaseInteractionExt:interact_start takes the time from self:_get_timer() (interactionext.lua 480, current
	-- build), so this door's own interaction gets a _get_timer of its own and no other lockpick changes. Set at map start
	-- and checked again at every press and reset.
	local GD_DOOR = 701465
	local GD_PICK = 1
	local function door_pick_time(why)
		local ok, msg = pcall(function()
			local unit = managers.worlddefinition and managers.worlddefinition:get_unit(GD_DOOR)
			if not (unit and alive(unit)) then
				return "the door (copy unit " .. tostring(GD_DOOR) .. ") not found, its lockpick unchanged"
			end
			local int = unit:interaction()
			if not (int and type(int._get_timer) == "function") then
				return "the door has no interaction with a _get_timer, its lockpick unchanged"
			end
			if int._ggc_pick_time == GD_PICK then
				return "still " .. tostring(int:_get_timer()) .. " s"
			end
			local was_ok, was = pcall(int._get_timer, int)
			int._get_timer = function()
				return GD_PICK
			end
			int._ggc_pick_time = GD_PICK
			return string.format("%s s now, whatever the skills (was %s s; interaction %s)", tostring(int:_get_timer()),
				was_ok and tostring(was) or "unknown", tostring(int.tweak_data))
		end)
		report("security door lockpick (" .. why .. ")", ok, msg)
	end

	-- Point 344 (Jayden 2026-11-28, "344 yes"): which character units the game has loaded, logged once 5 s after map
	-- start, so a hostage (344) and the guitar drill's guards (352) are known to be spawnable or not before anything spawns
	-- one (spawning a unit that is not loaded crashes the game below anything pcall catches). Nothing is loaded or spawned
	-- here: PackageManager:has only answers. First every unit of the game's character map
	-- (CharacterTweakData:character_map, path .. name .. "/" .. name), then the real heist's own guard and civilians.
	local CHECK_UNITS = {
		{role = "guard", name = "units/pd2_dlc_casino/characters/ene_secret_service_1_casino/ene_secret_service_1_casino"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_female_casino_1/civ_female_casino_1"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_female_casino_2/civ_female_casino_2"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_female_casino_3/civ_female_casino_3"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_casino_1/civ_male_casino_1"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_casino_2/civ_male_casino_2"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_casino_3/civ_male_casino_3"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_casino_4/civ_male_casino_4"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_casino_pitboss/civ_male_casino_pitboss"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_impersonator/civ_male_impersonator"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_business_casino_1/civ_male_business_casino_1"},
		{role = "civilian", name = "units/pd2_dlc_casino/characters/civ_male_business_casino_2/civ_male_business_casino_2"},
		{role = "civilian", name = "units/pd2_dlc_arena/characters/civ_female_party_alesso_1/civ_female_party_alesso_1"},
		{role = "civilian", name = "units/payday2/characters/civ_male_casual_2/civ_male_casual_2"},
	}
	local function log_loaded_characters(why)
		local ok, msg = pcall(function()
			if not (PackageManager and PackageManager.has) then
				return "this game build has no PackageManager:has, nothing checked"
			end
			local ids_unit = Idstring("unit")
			local function loaded(name)
				return PackageManager:has(ids_unit, Idstring(name)) and true or false
			end
			local char = tweak_data and tweak_data.character
			local map = char and type(char.character_map) == "function" and char:character_map()
			if type(map) == "table" then
				local total, count, lines = 0, 0, {}
				for group, data in pairs(map) do
					if type(data) == "table" and type(data.path) == "string" and type(data.list) == "table" then
						local found = {}
						for _, n in ipairs(data.list) do
							if type(n) == "string" then
								total = total + 1
								if loaded(data.path .. n .. "/" .. n) then
									found[#found + 1] = n
								end
							end
						end
						count = count + #found
						if #found > 0 then
							lines[#lines + 1] = tostring(group) .. " (" .. data.path .. "): " .. table.concat(found, ", ")
						end
					end
				end
				log(string.format("[GGC] loaded characters (%s): %d of the %d units in the game's character map", why, count, total))
				for _, line in ipairs(lines) do
					log("[GGC] loaded characters (" .. why .. "): " .. line)
				end
			else
				log("[GGC] loaded characters (" .. why .. "): this game build has no character map, only the named units checked")
			end
			local named = {}
			for _, row in ipairs(CHECK_UNITS) do
				named[#named + 1] = row.role .. " " .. (row.name:match("([^/]+)$") or row.name)
					.. (loaded(row.name) and " LOADED" or " not loaded")
			end
			return "the real heist's own: " .. table.concat(named, "; ")
		end)
		report("loaded characters (" .. why .. ")", ok, msg)
	end

	-- Point 355 (Jayden 2026-11-28: "after the security door is lockpicked, when youre about to tp the player freeze all
	-- mouse and keyboard movements for 2s (but allow them to open guitar case)"): from the reset 2 s after the door
	-- opens until FREEZE s after the landing on the spot, walking and mouse look do nothing and the speed he had is cut, so
	-- he lands exactly on the spot and angle whatever he was pressing. The interact key still works. Civilian mode already
	-- blocks jump, crouch, sprint and use item (playercivilian.lua 256-273). The look goes through
	-- FPCameraPlayerBase:_update_rot, called with the look axis every frame (fpcameraplayerbase.lua 125 and 438); the walk
	-- through _move_dir, which PlayerStandard:_determine_move_direction and PlayerCivilian:_update_check_actions set before
	-- PlayerStandard:update moves the player (playerstandard.lua 378-396 and 784). The button press's teleport has none.
	local FREEZE = 2
	local function frozen()
		return S.gd_freeze_until ~= nil and now() < S.gd_freeze_until
	end

	-- Installed at the first reset, once: while frozen the look gets no input and the walk no direction.
	local function hook_freeze()
		if S.gd_freeze_hooked then
			return true
		end
		local cam, std, civ = rawget(_G, "FPCameraPlayerBase"), rawget(_G, "PlayerStandard"), rawget(_G, "PlayerCivilian")
		if not (cam and type(cam._update_rot) == "function" and std and type(std._determine_move_direction) == "function"
			and civ and type(civ._update_check_actions) == "function") then
			return false
		end
		local update_rot = cam._update_rot
		cam._update_rot = function(self, axis, unscaled_axis)
			if frozen() then
				return update_rot(self, Vector3(), Vector3())
			end
			return update_rot(self, axis, unscaled_axis)
		end
		Hooks:PostHook(std, "_determine_move_direction", "GGCPractice_freeze_move", function(self)
			if frozen() then
				self._move_dir = nil
				self._normal_move_dir = nil
			end
		end)
		Hooks:PostHook(civ, "_update_check_actions", "GGCPractice_freeze_move_civilian", function(self)
			if frozen() then
				self._move_dir = nil
			end
		end)
		S.gd_freeze_hooked = true
		return true
	end

	-- The reset: frozen from now, and the landing (freeze_landed) sets the end FREEZE s after it. If the landing is never
	-- seen it ends 1 s past that anyway, so it can never stick.
	local function freeze_from_reset()
		S.gd_freeze_pending = now() + PITCH_WINDOW
		S.gd_freeze_until = now() + FREEZE + 1
		if hook_freeze() then
			log(string.format("[GGC] guitar drill: walking and looking frozen from the reset until %s s after the landing",
				tostring(FREEZE)))
		else
			S.gd_freeze_until = nil
			log("[GGC] guitar drill: this game build lacks FPCameraPlayerBase:_update_rot, PlayerStandard:_determine_move_direction"
				.. " or PlayerCivilian:_update_check_actions, no freeze")
		end
	end

	-- The landing on the spot after a reset (the warp_to watch below): FREEZE s from now, and the speed cut.
	local function freeze_landed(movement)
		if not (S.gd_freeze_pending and now() <= S.gd_freeze_pending) then
			return
		end
		S.gd_freeze_pending = nil
		S.gd_freeze_until = now() + FREEZE
		local state = movement and movement.current_state and movement:current_state()
		local cut = "no movement state, the speed left as it was"
		if state and state._last_velocity_xy then
			state._last_velocity_xy = Vector3()
			cut = "the speed cut"
		end
		DelayedCalls:Add("GGCGuitarFreezeEnd", FREEZE, function()
			log(string.format("[GGC] guitar drill: walking and looking released %s s after the landing", tostring(FREEZE)))
		end)
		log(string.format("[GGC] guitar drill: landed, walking and looking frozen for %s s (%s); the interact key still works",
			tostring(FREEZE), cut))
	end

	-- The split's name and correction as his config has them now, else as read 2026-11-27.
	local function split_config(row)
		local config = rawget(_G, "SubHeistTimerConfig")
		local splits = config and type(config.splits) == "table" and config.splits or {}
		for _, split in ipairs(splits) do
			if split.levelId == "kenaz" and split.scriptId == row.id then
				return split.name or row.name, split.timeCorrection or 0, "his config"
			end
		end
		return row.name, row.correction, "as read 2026-11-27, not in his config"
	end

	-- The line SubHeistTimer:onElementExecuted prints on the real heist (timer.lua): the session time less the split's
	-- correction, with the time since the mod's _lastTime after a "+", through its own formatTime and print, and
	-- _lastTime set as it sets it. The mod not loaded: nothing printed, the time logged.
	local function print_split(row)
		local ok, msg = pcall(function()
			local name, correction, from = split_config(row)
			local stats = managers.statistics
			if not (stats and stats.get_session_time_seconds) then
				return name .. ": this game build has no session time, nothing printed"
			end
			local t = stats:get_session_time_seconds() - correction
			local timer = rawget(_G, "SubHeistTimer")
			if not (timer and type(timer.print) == "function" and type(timer.formatTime) == "function") then
				return string.format("%s at %.2f s: Subsplits Timer is not loaded, nothing printed", name, t)
			end
			local text
			if timer._lastTime then
				text = string.format("%s: %s (+%s)", name, timer:formatTime(t), timer:formatTime(t - timer._lastTime))
			else
				text = string.format("%s: %s", name, timer:formatTime(t))
			end
			timer:print(text)
			timer._lastTime = t
			return string.format("%s (correction %s s, %s)", text, tostring(correction), from)
		end)
		report("subsplit", ok, msg)
	end

	-- A press starts a fresh comparison: the next line has no time since a previous one, as a heist's first split.
	local function fresh_comparison()
		local ok, msg = pcall(function()
			local timer = rawget(_G, "SubHeistTimer")
			if not timer then
				return "Subsplits Timer is not loaded"
			end
			timer._lastTime = nil
			return "a fresh subsplit comparison (Subsplits Timer's _lastTime cleared)"
		end)
		report("guitar drill button", ok, msg)
	end

	-- Point 346b: the camera's properties as PlayerMovement:warp_to reaches them (its current state's camera unit).
	local function camera_props(movement)
		local state = movement and movement.current_state and movement:current_state()
		local camera = state and state._camera_unit
		local base = camera and alive(camera) and camera:base()
		return base and base._camera_properties
	end

	-- Point 346b (his /pos on the spot: yaw -109.00, pitch -33.35): he lands looking where he looked. The teleport's
	-- landing (PlayerMovement:update_teleport) and make_sure's warp both run PlayerMovement:warp_to, which writes the
	-- camera's spin and pitch from the rotation it is given and hands that rotation to the unit itself
	-- (playermovement.lua), so a pitched rotation would tilt the player unit. Right after each warp onto the spot inside
	-- the window the same camera property gets PITCH, and the unit keeps the yaw-only rotation. Installed at the first
	-- press, once.
	local function hook_pitch()
		if S.landing_pitch_hooked then
			return true
		end
		local movement_class = rawget(_G, "PlayerMovement")
		if not (movement_class and type(movement_class.warp_to) == "function") then
			return false
		end
		Hooks:PostHook(movement_class, "warp_to", "GGCPractice_landing_pitch", function(self, pos)
			local ok, msg = pcall(function()
				if not (S.guitar_pitch_until and now() <= S.guitar_pitch_until and pos) then
					return nil
				end
				local dx, dy, dz = pos.x - STAND.pos[1], pos.y - STAND.pos[2], pos.z - STAND.pos[3]
				if dx * dx + dy * dy + dz * dz > 2500 then
					return nil
				end
				freeze_landed(self)
				local props = camera_props(self)
				if not props then
					return "no camera properties found, the pitch left as the warp set it"
				end
				props.pitch = PITCH
				S.guitar_pitch_set = true
				return string.format("pitch %s right after the warp onto the spot (spin %s, the unit's rotation yaw-only)",
					tostring(props.pitch), tostring(props.spin))
			end)
			if not ok or msg then
				report("guitar drill, landing pitch", ok, msg)
			end
		end)
		S.landing_pitch_hooked = true
		log("[GGC] guitar drill: PlayerMovement:warp_to watched for the landing pitch")
		return true
	end

	-- A press or a reset opens the window.
	local function look_ahead(why)
		S.guitar_pitch_until = now() + PITCH_WINDOW
		S.guitar_pitch_set = nil
		if not hook_pitch() then
			log("[GGC] guitar drill (" .. why .. "): no PlayerMovement:warp_to in this game build to watch, make_sure sets the pitch")
		end
	end

	-- Point 346a: after a press or a reset the player is as a real Golden Grin spawn in civilian mode leaves him. At that
	-- spawn (PlayerManager:spawned_player, _internal_load) the secondary is equipped and hidden (hide_equipped_unit, which
	-- also turns its gadget off), no gadget is remembered, the mask is not on, the movement state data has no
	-- mask_equipped and the camera has never held a weapon. Switched here from standard, PlayerCivilian:_enter hides
	-- nothing and only plays the unequip animation, and at a press the standard state's own "use" animation
	-- (PlayerStandard:_check_action_interact, after the interaction's sequence has already set civilian mode) replaces it
	-- on the same camera: the weapon stayed in view, its laser on. One frame later each difference goes: the actions that
	-- would bring the weapon back (aiming, a reload, a melee) end, the state data a spawn has not set and what the switch
	-- carried over (the weapon-switch timers, the selection PlayerCivilian:exit would equip again) are cleared, the weapon
	-- is hidden with no gadget remembered, the mask set not visible, and the unequip played again if the camera holds the
	-- weapon or the press's "use" ran after civilian mode began. Masking up then plays the real mask_equip (1.6 s), which
	-- shows the secondary as the real heist does.
	local function as_at_spawn(why, at_press, use_before)
		local ok, msg = pcall(function()
			local pm = managers.player
			local player = pm and pm:player_unit()
			if not (player and alive(player)) then
				return "no player unit"
			end
			local state_name = pm.current_state and pm:current_state()
			if state_name ~= "civilian" then
				return "state " .. tostring(state_name) .. ", not civilian: left as it is"
			end
			local movement, inventory, camera = player:movement(), player:inventory(), player:camera()
			local state = movement and movement.current_state and movement:current_state()
			local data = movement and movement._state_data
			if not (state and data and inventory and camera) then
				return "no movement state, state data, inventory or camera: nothing done"
			end
			local t = pm:player_timer():time()
			local done, missing, unequip = {}, {}, nil
			if at_press and data.interact_redirect_t ~= nil and data.interact_redirect_t ~= use_before then
				unequip = "the press's use animation ran after civilian mode began"
			end
			if data.in_steelsight and state._interupt_action_steelsight then
				state:_interupt_action_steelsight(t)
				unequip = unequip or "aiming ended"
			end
			if state._is_reloading and state:_is_reloading() and state._interupt_action_reload then
				state:_interupt_action_reload(t)
				unequip = unequip or "a reload ended"
			end
			if state._is_meleeing and state:_is_meleeing() and state._interupt_action_melee then
				state:_interupt_action_melee(t)
				unequip = unequip or "a melee ended"
			end
			local cleared = {}
			for _, key in ipairs({"mask_equipped", "previous_state", "interact_redirect_t", "uncovered"}) do
				if data[key] ~= nil then
					cleared[#cleared + 1] = key
					data[key] = nil
				end
			end
			local standard = movement._states and movement._states.standard
			for _, s in ipairs({state, standard}) do
				for _, key in ipairs({"_previous_equipped_selection", "_equip_weapon_expire_t", "_unequip_weapon_expire_t",
					"_change_weapon_data"}) do
					if s[key] ~= nil then
						cleared[#cleared + 1] = key
						s[key] = nil
					end
				end
			end
			done[#done + 1] = "cleared: " .. (#cleared > 0 and table.concat(cleared, ", ") or "nothing was set")
			if inventory.hide_equipped_unit then
				inventory:hide_equipped_unit()
			else
				missing[#missing + 1] = "PlayerInventory:hide_equipped_unit"
			end
			local memories = 0
			for _, selection in pairs(inventory.available_selections and inventory:available_selections() or {}) do
				local b = selection.unit and alive(selection.unit) and selection.unit:base()
				if b then
					if b._last_gadget_idx ~= nil then
						memories = memories + 1
					end
					b._last_gadget_idx = nil
				end
			end
			done[#done + 1] = string.format("selection %s hidden with its gadget off, %d gadget memories cleared",
				tostring(inventory.equipped_selection and inventory:equipped_selection()), memories)
			if inventory.set_mask_visibility then
				inventory:set_mask_visibility(false)
				done[#done + 1] = "mask not visible"
			else
				missing[#missing + 1] = "PlayerInventory:set_mask_visibility"
			end
			local anim = camera.anim_data and camera:anim_data()
			if anim and anim.equipped then
				unequip = unequip or "the camera still held the weapon"
			end
			if not unequip then
				done[#done + 1] = "the camera holds no weapon"
			elseif state._play_unequip_animation then
				state:_play_unequip_animation()
				done[#done + 1] = "unequip played again (" .. unequip .. ")"
			else
				missing[#missing + 1] = "PlayerStandard:_play_unequip_animation"
			end
			if #missing > 0 then
				done[#done + 1] = "not in this game build: " .. table.concat(missing, ", ")
			end
			return table.concat(done, "; ")
		end)
		report("guitar drill, casing as at spawn (" .. why .. ")", ok, msg)
	end

	-- One frame later, when the press's own "use" animation has begun; the mark it moves is read now, before it runs.
	local function casing_next_frame(why, at_press)
		local player = managers.player and managers.player:player_unit()
		local movement = player and alive(player) and player:movement()
		local use_before = movement and movement._state_data and movement._state_data.interact_redirect_t
		DelayedCalls:Add("GGCGuitarCasing", 0, function()
			as_at_spawn(why, at_press, use_before)
		end)
	end

	-- 0.3 s after a press or a reset: on STAND and in civilian mode, where the mission's teleport and player state put
	-- him. What they left undone (a teleport refused for its instigator, a state the game kept) the hook does, and logs.
	local function make_sure(why)
		DelayedCalls:Add("GGCGuitarCheck", 0.3, function()
			local ok, msg = pcall(function()
				local pm = managers.player
				local player = pm and pm:player_unit()
				if not (player and alive(player)) then
					return "no player unit"
				end
				local done = {}
				local p = player:position()
				local dx, dy, dz = p.x - STAND.pos[1], p.y - STAND.pos[2], p.z - STAND.pos[3]
				local off = math.sqrt(dx * dx + dy * dy + dz * dz)
				if off > 300 and pm.warp_to then
					pm:warp_to(Vector3(STAND.pos[1], STAND.pos[2], STAND.pos[3]), Rotation(STAND.yaw, 0, 0))
					done[#done + 1] = string.format("%.0f cm from the spot, warped onto it", off)
				else
					done[#done + 1] = string.format("on the spot (%.0f cm off)", off)
				end
				local state = pm.current_state and pm:current_state()
				if state ~= "civilian" and pm.set_player_state then
					pm:set_player_state("civilian")
					done[#done + 1] = string.format("state %s, set to civilian: now %s", tostring(state),
						tostring(pm:current_state()))
					casing_next_frame(why .. ", civilian mode set here", false)
				else
					done[#done + 1] = "in civilian mode"
				end
				-- Point 346b: no warp onto the spot seen since the press (the watch missing, or a build whose teleport does not
				-- warp through PlayerMovement:warp_to): the pitch is set now instead.
				if not S.guitar_pitch_set then
					local props = camera_props(player:movement())
					if props then
						props.pitch = PITCH
						S.guitar_pitch_set = true
						done[#done + 1] = "no landing warp seen, pitch " .. tostring(PITCH) .. " set now"
					else
						done[#done + 1] = "no landing warp seen and no camera properties found, pitch not set"
					end
				end
				local view = player:camera() and player:camera():rotation()
				if view then
					done[#done + 1] = string.format("view yaw %.2f pitch %.2f", view:yaw(), view:pitch())
				end
				return table.concat(done, "; ")
			end)
			S.guitar_pitch_until = nil
			report("guitar drill (" .. why .. ")", ok, msg)
		end)
	end

	local function guitar_element(name)
		if name == "guitar_startup" then
			door_pick_time("map start")
			DelayedCalls:Add("GGCLoadedCharacters", 5, function()
				log_loaded_characters("map start")
			end)
		elseif name == "guitar_button_pressed" then
			door_pick_time("button press")
			fresh_comparison()
			look_ahead("button press")
			casing_next_frame("button press", true)
			make_sure("button press")
		elseif name == "guitar_reset" then
			door_pick_time("reset")
			freeze_from_reset()
			look_ahead("2 s after the door opened")
			casing_next_frame("2 s after the door opened", false)
			make_sure("2 s after the door opened")
		elseif SPLITS[name] then
			print_split(SPLITS[name])
		end
		if LOGGED[name] then
			log("[GGC] " .. LOGGED[name])
		end
	end

	-- Hooked like the red practice: every enabled mission element, by its editor name.
	Hooks:PostHook(base, "on_executed", "GGCPractice_guitar", function(self)
		local name = self._editor_name
		if type(name) == "string" and self._values and self._values.enabled then
			local ok, err = pcall(guitar_element, name)
			if not ok then
				log("[GGC] guitar drill block failed on " .. name .. ": " .. tostring(err))
			end
		end
	end)
end
-- Locker rooms and the casino PC (points 328, 329, 330 and 334, Jayden 2026-11-23, approved), default map only. The
-- buttons, the keypads, the gates and the PC's interaction are mission elements; this block gives the USB and writes
-- the presses to the BLT log. Nothing here talks in chat.
do
	-- Point 334: the casino PC (copy unit 701682) runs enable_interaction 2 s after map start; its outline is that
	-- interaction's contour. The interaction is probably cas_copy_usb (interactiontweakdata: special_equipment
	-- cas_usb_key, equipment_consume), so the player gets a cas_usb_key 5 s after map start, when the loadout
	-- is there (the refill waits as long); with no player yet, again every 2 s, 10 times at most. The game's own
	-- add_special, silent (no "obtained" banner). The key lives in this heist's player data only.
	local USB = "cas_usb_key"
	local LOGGED = {
		spawn_lr03_pressed = "teleport-to-spawn button pressed (guard_room_03 copy)",
		spawn_lr02_pressed = "teleport-to-spawn button pressed (guard_room_02 copy)",
		keypad_respawn_lr03_pressed = "keypad respawn button pressed (guard_room_03 copy): the three keypads reset and both gates closed in 1 s",
		keypad_respawn_lr02_pressed = "keypad respawn button pressed (guard_room_02 copy): the three keypads reset and both gates closed in 1 s",
		locker_code_right = "locker-room keypad: right code, the shared code rerolls in 1 s",
		locker_gates_close = "both locker-room gates closed (state_close)",
		pc_enable_interaction = "casino PC (copy unit 701682): enable_interaction run",
	}

	local function give_usb(tries)
		local ok, msg = pcall(function()
			local specials = tweak_data.equipments and tweak_data.equipments.specials
			if not (specials and specials[USB]) then
				return "not given, this game build has no special equipment " .. USB
			end
			local pm = managers.player
			if not (pm and pm.add_special and pm.has_special_equipment) then
				return "not given, this game build has no add_special"
			end
			local player = pm:player_unit()
			if not (player and alive(player)) then
				return nil
			end
			if pm:has_special_equipment(USB) then
				return "already carried"
			end
			pm:add_special({name = USB, silent = true})
			return pm:has_special_equipment(USB) and "given" or "not given (add_special refused it)"
		end)
		if ok and msg == nil then
			if tries > 0 then
				DelayedCalls:Add("GGCUsbKey", 2, function()
					give_usb(tries - 1)
				end)
				return
			end
			msg = "not given, no player unit"
		end
		log("[GGC] casino PC: USB key " .. (ok and msg or ("failed: " .. tostring(msg))))
	end

	-- Hooked like the red practice: every enabled mission element, by its editor name.
	Hooks:PostHook(base, "on_executed", "GGCPractice_locker", function(self)
		local name = self._editor_name
		if type(name) ~= "string" or not (self._values and self._values.enabled) then
			return
		end
		if name == "locker_extras_startup" then
			DelayedCalls:Add("GGCUsbKey", 5, function()
				give_usb(10)
			end)
		elseif LOGGED[name] then
			log("[GGC] " .. LOGGED[name])
		end
	end)
end
-- Copy marks (point 311, Jayden 2026-11-19, approved), default map only: from inside the game Jayden marks which
-- parts of the scenery copy to keep and which to take out; everything the commands record goes to the BLT log.
--   /box       twice: the corners of an area to keep. It spans x and y between them, and z from the lower corner's
--              feet - 100 to the higher corner's feet + 400 (a room's height when both stand on one floor).
--   /mark      hides the first copy unit the view ray hits within REACH (the ray /pos uses); its collision stays.
--   /mark all  hides every copy unit with the name of the one ahead.
--   /unmark    shows again what the last /mark or /mark all hid; each /unmark goes one further back.
-- Nothing inside COPY_PROTECT_BOXES or inside a /box of this map load is hidden ("dont touch any that i marked in
-- /box"). A typed command gets one chat reply (none for the first /box corner), and nothing else here talks.
do
	local FIRST = 700000     -- the copy's first unit id; the practice map's own units are below it
	local REACH = 2000     -- cm
	-- COPY_PROTECT_BOXES as built: {min x, min y, min z}, {max x, max y, max z} in copy coordinates.
	local PROTECT = {

	}
	-- Every copy unit's name: NAMES holds each name once, KIND[id - FIRST + 1] is the unit's place in NAMES (0: an
	-- id the removal rules left unused).
	local NAMES = {
		"core/units/light_omni/light_omni",
		"core/units/light_spot/light_spot",
		"units/dev_tools/editable_text_long/editable_text_long",
		"units/dev_tools/level_tools/dev_ai_vis_blocker/dev_ai_vis_blocker_005x1x2m",
		"units/dev_tools/level_tools/dev_ai_vis_blocker/dev_ai_vis_blocker_005x2x2m",
		"units/dev_tools/level_tools/dev_ai_vis_blocker/dev_ai_vis_blocker_005x6x12m",
		"units/dev_tools/level_tools/dev_ai_vis_blocker/dev_ai_vis_blocker_005x6x6m",
		"units/dev_tools/level_tools/dev_bag_collision/dev_bag_collision_1x1m",
		"units/dev_tools/level_tools/dev_bag_collision/dev_bag_collision_1x3m",
		"units/dev_tools/level_tools/dev_bag_collision/dev_bag_collision_4x3m",
		"units/dev_tools/level_tools/dev_bag_collision/dev_bag_collision_8x32m",
		"units/dev_tools/level_tools/dev_bag_collision/dev_bag_collision_8x3m",
		"units/dev_tools/level_tools/dev_collision/dev_collision_1x3m",
		"units/dev_tools/level_tools/dev_collision/dev_collision_4x3m",
		"units/dev_tools/level_tools/dev_door_blocker/dev_door_blocker_1x1x3",
		"units/dev_tools/level_tools/dev_door_blocker/dev_door_blocker_1x2x3",
		"units/dev_tools/level_tools/dev_door_blocker/dev_door_blocker_1x4x3",
		"units/dev_tools/level_tools/dev_nav_blocker/dev_nav_blocker_1x1x3m",
		"units/dev_tools/level_tools/dev_nav_blocker/dev_nav_blocker_1x3m",
		"units/dev_tools/level_tools/dev_nav_blocker/dev_nav_blocker_2x3m",
		"units/dev_tools/level_tools/dev_nav_splitter/dev_nav_splitter_2x3m",
		"units/dev_tools/level_tools/shadow_caster_10x10",
		"units/dev_tools/level_tools/shadow_caster_20x20",
		"units/dev_tools/level_tools/shadow_caster_5x5",
		"units/lights/light_omni_shadow_projection_01/light_omni_shadow_projection_01",
		"units/lights/light_projection_01/light_projection_01",
		"units/payday2/architecture/bnk/bnk_int_trolley",
		"units/payday2/architecture/cas/cas_prop_playingcard_d",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_far_building_a",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_far_building_b",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_far_building_d",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_houseblock",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_mid_building_a",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_mid_building_b",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_mountain_east",
		"units/payday2/architecture/cas_bdrop/cas_bdrop_mountain_west",
		"units/payday2/architecture/ind/ind_ext_level/ind_ext_fence_1m1m_above_door",
		"units/payday2/architecture/ind/ind_ext_level/ind_ext_fence_2m1m_shorter",
		"units/payday2/architecture/ind/ind_ext_level/ind_ext_fence_2m_shorter",
		"units/payday2/architecture/ind/ind_ext_level/ind_ext_fence_door",
		"units/payday2/architecture/ind/ind_ext_level/ind_ext_fence_pole_2m",
		"units/payday2/architecture/lux/lux_int_lightspot1_mid_a",
		"units/payday2/equipment/gen_equipment_camera_hackingtool/gen_equipment_camera_hackingtool",
		"units/payday2/equipment/gen_equipment_grenade_crate/gen_equipment_explosives_case_single",
		"units/payday2/equipment/gen_equipment_shape_charge_plantable/gen_equipment_shape_charge_plantable",
		"units/payday2/equipment/gen_equipment_zipline_motor/gen_equipment_zipline_motor",
		"units/payday2/equipment/gen_interactable_door_wooden_a/gen_interactable_door_wooden_a",
		"units/payday2/equipment/gen_interactable_drill_small/gen_interactable_drill_small_no_jam",
		"units/payday2/equipment/gen_interactable_hack_computer/gen_interactable_hack_computer_b",
		"units/payday2/pickups/gen_pku_money/gen_pku_money",
		"units/payday2/props/bnk_prop_office_chair_visitor/bnk_prop_office_chair_visitor",
		"units/payday2/props/bnk_prop_office_desk_shelves/bnk_prop_office_desk_left",
		"units/payday2/props/bnk_prop_office_desk_shelves/bnk_prop_office_desk_top_straight",
		"units/payday2/props/bnk_prop_security_keybox/bnk_prop_security_keybox",
		"units/payday2/props/bnk_prop_teller_billshelf/bnk_prop_teller_billshelf",
		"units/payday2/props/bnk_prop_teller_pen/bnk_prop_teller_pen",
		"units/payday2/props/bnk_prop_vault_table/bnk_prop_vault_table",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_1",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_2",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_2_b_stack",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_2_stack",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_3",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_5",
		"units/payday2/props/com_prop_club_bottles/com_prop_club_bottle_6",
		"units/payday2/props/com_prop_club_light_moving/com_prop_club_light_moving",
		"units/payday2/props/com_prop_election_lamp_ceiling_small/com_prop_election_lamp_ceiling_small",
		"units/payday2/props/com_prop_falcogini_stand/com_prop_falcogini_angled_stand",
		"units/payday2/props/com_prop_falcogini_stand/com_prop_falcogini_raised_stand",
		"units/payday2/props/com_prop_janitor_boxes/com_prop_janitor_boxes",
		"units/payday2/props/com_prop_janitor_boxes/com_prop_janitor_boxes_1",
		"units/payday2/props/com_prop_janitor_boxes/com_prop_janitor_boxes_2",
		"units/payday2/props/com_prop_jewelry_bag/jewelry_necklace_box_2",
		"units/payday2/props/com_prop_mall_bench/com_prop_mall_bench",
		"units/payday2/props/com_prop_store_alarm/com_prop_store_alarm",
		"units/payday2/props/com_prop_vent_ceiling/com_prop_vent_ceiling",
		"units/payday2/props/com_prop_vent_ceiling/com_prop_vent_ceiling_b",
		"units/payday2/props/gen_prop_glow/gen_prop_glow_neon_02",
		"units/payday2/props/gen_prop_long_lamp/gen_prop_long_lamp",
		"units/payday2/props/gen_prop_long_lamp/gen_prop_long_lamp_v2",
		"units/payday2/props/gen_prop_long_lamp/gen_prop_long_lamp_v3",
		"units/payday2/props/gen_prop_long_lamp/gen_prop_long_lamp_v5",
		"units/payday2/props/lxa_prop_bathroom_shower/lxa_prop_bathroom_shower_nozzle",
		"units/payday2/props/off_prop_appliance_computer/off_prop_appliance_computer",
		"units/payday2/props/off_prop_ceiling/off_prop_ceiling_duct_1_a_black",
		"units/payday2/props/off_prop_ceiling/off_prop_ceiling_duct_1_a_curve_black",
		"units/payday2/props/off_prop_ceiling/off_prop_ceiling_duct_1_b_curve_black",
		"units/payday2/props/stn_prop_armory_shelf_ammo/stn_prop_armory_shelf_ammo",
		"units/payday2/props/stn_prop_armory_shelf_weapons/stn_prop_armory_shelf_weapons",
		"units/payday2/props/stn_prop_courtyard_plantsection_end_variation/stn_prop_courtyard_plantsection_end_variation",
		"units/payday2/props/stn_prop_courtyard_plantsection_tile/stn_prop_courtyard_plantsection_tile",
		"units/payday2/props/stn_prop_office_filecabinet_a_01/stn_prop_office_filecabinet_a_01",
		"units/payday2/props/str_prop_decal_graffiti_clans/str_prop_decal_graffiti_clans_tcn",
		"units/payday2/vehicles/air_vehicle_blackhawk/helicopter_cops_ref",
		"units/payday2/vehicles/str_vehicle_car_modernsedan/str_vehicle_car_modernsedan",
		"units/payday2/vehicles/str_vehicle_car_sport/str_vehicle_car_sport1",
		"units/payday2/vehicles/str_vehicle_car_sport/str_vehicle_car_sport2",
		"units/pd2_dlc2/architecture/gov_c_int/gov_c_int_elevator_inside",
		"units/pd2_dlc2/architecture/gov_d_int/gov_d_int_decal_mull_3x3m",
		"units/pd2_dlc2/architecture/gov_d_int/gov_d_int_decal_mull_5x2m",
		"units/pd2_dlc2/architecture/gov_d_int/gov_d_int_sign_archives",
		"units/pd2_dlc2/csgo_models/props_bank/construction_lift_cs",
		"units/pd2_dlc2/csgo_models/props_foliage/urban_hedge_256_128_high",
		"units/pd2_dlc2/csgo_models/props_urban/hotel_ceiling_firealarm001",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_corner",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_corner_variation_1",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_corner_variation_2",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_left",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_right",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_straight",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_console_straight_variation_2",
		"units/pd2_dlc2/props/gen_prop_security_console/gen_prop_security_monitor_hanging_02",
		"units/pd2_dlc_arena/props/editable_text_caslon/editable_text_caslon",
		"units/pd2_dlc_casino/architecture/cas_bdrop_mid_casino_a/cas_bdrop_mid_casino_a",
		"units/pd2_dlc_casino/architecture/cas_bdrop_mid_casino_b/cas_bdrop_mid_casino_b",
		"units/pd2_dlc_casino/architecture/cas_bdrop_mid_casino_c/cas_bdrop_mid_casino_c",
		"units/pd2_dlc_casino/architecture/cas_bdrop_near_casino/cas_bdrop_near_casino_a",
		"units/pd2_dlc_casino/architecture/cas_bdrop_near_casino/cas_bdrop_near_casino_b",
		"units/pd2_dlc_casino/architecture/cas_bdrop_near_casino/cas_bdrop_near_casino_c",
		"units/pd2_dlc_casino/architecture/cas_corridors_employe/cas_corridors_employe",
		"units/pd2_dlc_casino/architecture/cas_elevator_door/cas_elevator_door",
		"units/pd2_dlc_casino/architecture/cas_employee_door/cas_employee_door",
		"units/pd2_dlc_casino/architecture/cas_ext_casino_back_01/cas_ext_casino_back_01",
		"units/pd2_dlc_casino/architecture/cas_ext_casino_back_02/cas_ext_casino_back_02",
		"units/pd2_dlc_casino/architecture/cas_ext_casino_front_01/cas_ext_casino_front_01",
		"units/pd2_dlc_casino/architecture/cas_ext_casino_front_02/cas_ext_casino_front_02",
		"units/pd2_dlc_casino/architecture/cas_ext_casino_middle_left/cas_ext_casino_middle_left",
		"units/pd2_dlc_casino/architecture/cas_ext_casino_middle_right/cas_ext_casino_middle_right",
		"units/pd2_dlc_casino/architecture/cas_ext_fence_left/cas_ext_fence_left",
		"units/pd2_dlc_casino/architecture/cas_ext_fence_right/cas_ext_fence_right",
		"units/pd2_dlc_casino/architecture/cas_ext_gate/cas_ext_gate",
		"units/pd2_dlc_casino/architecture/cas_ext_pillar_window_corner_pillar_4m/cas_ext_pillar_window_corner_pillar_4m",
		"units/pd2_dlc_casino/architecture/cas_ext_roof_02/cas_ext_roof_02",
		"units/pd2_dlc_casino/architecture/cas_ext_single_doors/cas_ext_single_doors",
		"units/pd2_dlc_casino/architecture/cas_ext_terrace_railling/cas_ext_terrace_railling",
		"units/pd2_dlc_casino/architecture/cas_ext_terrace_railling_pillar/cas_ext_terrace_railling_pillar",
		"units/pd2_dlc_casino/architecture/cas_ext_win_collumn/cas_ext_win_collumn",
		"units/pd2_dlc_casino/architecture/cas_ext_yard_area_02/cas_ext_yard_area_02",
		"units/pd2_dlc_casino/architecture/cas_ext_yard_area_03/cas_ext_yard_area_03",
		"units/pd2_dlc_casino/architecture/cas_gardentrance_pillar_8m/cas_gardentrance_pillar_8m",
		"units/pd2_dlc_casino/architecture/cas_hotel_room_door/cas_hotel_room_door",
		"units/pd2_dlc_casino/architecture/cas_int_arch_left_pillar/cas_int_arch_left_pillar",
		"units/pd2_dlc_casino/architecture/cas_int_arch_top/cas_int_arch_top",
		"units/pd2_dlc_casino/architecture/cas_int_bar_btm_01/cas_int_bar_btm_01",
		"units/pd2_dlc_casino/architecture/cas_int_bar_btm_03/cas_int_bar_btm_03",
		"units/pd2_dlc_casino/architecture/cas_int_bar_btm_corner/cas_int_bar_btm_corner",
		"units/pd2_dlc_casino/architecture/cas_int_bar_top/cas_int_bar_top",
		"units/pd2_dlc_casino/architecture/cas_int_bar_top_corner/cas_int_bar_top_corner",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_arch_5m/cas_int_corridor_arch_5m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_arch_5x2m/cas_int_corridor_arch_5x2m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_25cm/cas_int_corridor_wall_25cm",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_3m/cas_int_corridor_wall_3m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_4m/cas_int_corridor_wall_4m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_5m/cas_int_corridor_wall_5m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_door_single_frame_5m/cas_int_corridor_wall_door_single_frame_5m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_double_door_frame_4m/cas_int_corridor_wall_double_door_frame_4m",
		"units/pd2_dlc_casino/architecture/cas_int_corridor_wall_double_door_frame_5m/cas_int_corridor_wall_double_door_frame_5m",
		"units/pd2_dlc_casino/architecture/cas_int_curtain_3x4m_b/cas_int_curtain_3x4m_b",
		"units/pd2_dlc_casino/architecture/cas_int_curtain_4x4m/cas_int_curtain_4x4m",
		"units/pd2_dlc_casino/architecture/cas_int_curtain_5x4m_b/cas_int_curtain_5x4m_b",
		"units/pd2_dlc_casino/architecture/cas_int_front_lobby/cas_int_front_lobby",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_ceiling_2x2m/cas_int_gambling_ceiling_2x2m",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_ceiling_4x4m/cas_int_gambling_ceiling_4x4m",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_floor_2x2m_02/cas_int_gambling_floor_2x2m_02",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_floor_2x2m_03/cas_int_gambling_floor_2x2m_03",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_floor_4x4m_02/cas_int_gambling_floor_4x4m_02",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_floor_4x4m_03/cas_int_gambling_floor_4x4m_03",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_ledge/cas_int_gambling_ledge",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_ledge_2x2m/cas_int_gambling_ledge_2x2m",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_ledge_corner/cas_int_gambling_ledge_corner",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_pillar_5m/cas_int_gambling_pillar_5m",
		"units/pd2_dlc_casino/architecture/cas_int_gambling_pillar_5m_v3/cas_int_gambling_pillar_5m_v3",
		"units/pd2_dlc_casino/architecture/cas_int_guard_room/cas_int_guard_room",
		"units/pd2_dlc_casino/architecture/cas_int_lobby_pillar_5m/cas_int_lobby_pillar_5m",
		"units/pd2_dlc_casino/architecture/cas_int_lobby_wall_25cm/cas_int_lobby_wall_25cm",
		"units/pd2_dlc_casino/architecture/cas_int_lobby_wall_5x1m/cas_int_lobby_wall_5x1m",
		"units/pd2_dlc_casino/architecture/cas_int_pillars/cas_int_pillars",
		"units/pd2_dlc_casino/architecture/cas_int_reception_bd/cas_int_reception_bd",
		"units/pd2_dlc_casino/architecture/cas_int_reception_counter/cas_int_reception_counter",
		"units/pd2_dlc_casino/architecture/cas_int_reception_pillar_01/rp_cas_int_reception_pillar_01",
		"units/pd2_dlc_casino/architecture/cas_int_side_hall_01/cas_int_side_hall_01",
		"units/pd2_dlc_casino/architecture/cas_int_side_hall_02/cas_int_side_hall_02",
		"units/pd2_dlc_casino/architecture/cas_int_toilet_01/cas_int_toilet_01",
		"units/pd2_dlc_casino/architecture/cas_int_toilet_02/cas_int_toilet_02",
		"units/pd2_dlc_casino/architecture/cas_int_wall_patch_01/cas_int_wall_patch_01",
		"units/pd2_dlc_casino/architecture/cas_prop_ext_creeper/cas_prop_ext_creeper",
		"units/pd2_dlc_casino/architecture/cas_sliding_window/cas_sliding_window",
		"units/pd2_dlc_casino/architecture/cas_toillet_boot_door/cas_toillet_door",
		"units/pd2_dlc_casino/architecture/cas_vault_01/cas_vault_01",
		"units/pd2_dlc_casino/architecture/reception_cashier/reception_cashier",
		"units/pd2_dlc_casino/architecture/rp_cas_int_vault_ceiling_4x4m/rp_cas_int_vault_ceiling_4x4m",
		"units/pd2_dlc_casino/dev/cas_dev_gambling_chips/cas_dev_gambling_chips",
		"units/pd2_dlc_casino/dev/cas_gen_square_drop_marker_2x3_fireworks/cas_gen_square_drop_marker_2x3_fireworks",
		"units/pd2_dlc_casino/dev/cas_gen_square_drop_marker_2x3_watertank/cas_gen_square_drop_marker_2x3_watertank",
		"units/pd2_dlc_casino/dev/invisible_interaction_ignite_fireworks/invisible_interaction_ignite_fireworks",
		"units/pd2_dlc_casino/environment/balcon/cas_int_car_stage",
		"units/pd2_dlc_casino/environment/balcon/cas_int_stairs_small",
		"units/pd2_dlc_casino/environment/balcon/cas_int_stairs_small_carpet",
		"units/pd2_dlc_casino/environment/balcon/cas_int_stairs_small_oval",
		"units/pd2_dlc_casino/environment/cas_ext/cas_ext_big_golden_grin",
		"units/pd2_dlc_casino/environment/cas_ext_gates/cas_ext_gates",
		"units/pd2_dlc_casino/environment/cas_ext_terrace_stairs/cas_ext_terrace_stairs_left",
		"units/pd2_dlc_casino/environment/cas_int/cas_controlroom_door/cas_controlroom_door",
		"units/pd2_dlc_casino/environment/cas_int/cas_corridor_fence/cas_corridor_fence",
		"units/pd2_dlc_casino/environment/cas_int/cas_corridors_employee/cas_prop_light_cones_whiteish_square",
		"units/pd2_dlc_casino/environment/cas_int/cas_corridors_employee/cas_prop_light_cones_whiteish_square_floor",
		"units/pd2_dlc_casino/environment/cas_int/cas_corridors_employee/cas_prop_light_cones_whiteish_square_small",
		"units/pd2_dlc_casino/environment/cas_int/cas_gambling_hall/cas_int_gambling_fence_all_01",
		"units/pd2_dlc_casino/environment/cas_int/cas_int_fence_door/cas_int_fence_door",
		"units/pd2_dlc_casino/environment/cas_int/cas_lavatory/cas_toil_lavatory",
		"units/pd2_dlc_casino/environment/cas_int/cas_lobby/cas_int_reception_02",
		"units/pd2_dlc_casino/environment/cas_int/cas_security_window_8m/cas_security_window_8m",
		"units/pd2_dlc_casino/environment/cas_int/cas_securityroom_door/cas_securityroom_door",
		"units/pd2_dlc_casino/environment/cas_int/cas_vault_stairs/cas_vault_stairs",
		"units/pd2_dlc_casino/environment/cas_int/cas_walls/casino_toillet_wall/cas_toillet_boot_wall",
		"units/pd2_dlc_casino/environment/cas_int/cas_weak_floor/cas_weak_floor",
		"units/pd2_dlc_casino/environment/cas_int/cas_weak_floor_collision/cas_weak_floor_collision",
		"units/pd2_dlc_casino/environment/cas_light_cones/cas_prop_light_cones_orange_v2",
		"units/pd2_dlc_casino/props/cas_bedroom_door/cas_bedroom_door",
		"units/pd2_dlc_casino/props/cas_bedroom_door/cas_bedroom_double_door",
		"units/pd2_dlc_casino/props/cas_bedroom_painting/cas_bedroom_painting_var1",
		"units/pd2_dlc_casino/props/cas_bedroom_painting/cas_bedroom_painting_var2",
		"units/pd2_dlc_casino/props/cas_bedroom_props/cas_bedroom_bedstand",
		"units/pd2_dlc_casino/props/cas_bedroom_tablelamp/cas_bedroom_tablelamp",
		"units/pd2_dlc_casino/props/cas_casino_emblem/cas_casino_emblem",
		"units/pd2_dlc_casino/props/cas_elevator_door_switch/cas_elevator_door_switch",
		"units/pd2_dlc_casino/props/cas_grandentrance_door/cas_grandentrance_door",
		"units/pd2_dlc_casino/props/cas_int_keyboard/cas_int_keyboard",
		"units/pd2_dlc_casino/props/cas_pku_c4_no_attention/cas_pku_c4_no_attention",
		"units/pd2_dlc_casino/props/cas_prop_bar_chair/cas_prop_bar_chair",
		"units/pd2_dlc_casino/props/cas_prop_c4_wire/cas_prop_c4_wire",
		"units/pd2_dlc_casino/props/cas_prop_cashier_cabinet/cas_prop_cashier_cabinet",
		"units/pd2_dlc_casino/props/cas_prop_cashier_cart/cas_prop_cashier_cart",
		"units/pd2_dlc_casino/props/cas_prop_cashout_ticket/cas_prop_cashout_ticket",
		"units/pd2_dlc_casino/props/cas_prop_concrete_hole/cas_prop_concrete_hole",
		"units/pd2_dlc_casino/props/cas_prop_corridor_pipes/cas_prop_corridor_pipes",
		"units/pd2_dlc_casino/props/cas_prop_drill/cas_prop_watertank_static",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_bottom_drill_bottom_left_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_bottom_drill_bottom_right_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_bottom_drill_top_left_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_bottom_drill_top_right_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_top_drill_bottom_left_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_top_drill_bottom_right_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_top_drill_top_left_cable",
		"units/pd2_dlc_casino/props/cas_prop_drill_cables/cas_prop_top_drill_top_right_cable",
		"units/pd2_dlc_casino/props/cas_prop_fire_extinguisher/cas_prop_fire_extinguisher",
		"units/pd2_dlc_casino/props/cas_prop_fireworks/cas_prop_fireworks",
		"units/pd2_dlc_casino/props/cas_prop_gambling_crapstable/cas_prop_gambling_crapstable",
		"units/pd2_dlc_casino/props/cas_prop_gambling_roulette/cas_prop_gambling_roulette",
		"units/pd2_dlc_casino/props/cas_prop_gambling_showgirl/cas_prop_gambling_showgirl_spotlight",
		"units/pd2_dlc_casino/props/cas_prop_gambling_showgirl/cas_prop_gambling_showgirl_statue",
		"units/pd2_dlc_casino/props/cas_prop_gambling_signs/cas_prop_gambling_sign_big_a",
		"units/pd2_dlc_casino/props/cas_prop_gambling_signs/cas_prop_gambling_sign_big_b",
		"units/pd2_dlc_casino/props/cas_prop_gambling_signs/cas_prop_gambling_sign_medium_a",
		"units/pd2_dlc_casino/props/cas_prop_gambling_signs/cas_prop_gambling_sign_medium_b",
		"units/pd2_dlc_casino/props/cas_prop_gambling_signs/cas_prop_gambling_sign_small_a",
		"units/pd2_dlc_casino/props/cas_prop_gambling_signs/cas_prop_gambling_sign_small_b",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_a/cas_prop_gambling_slotmachine_a",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_a_base_high/cas_prop_gambling_slotmachine_a_base_high",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_b/cas_prop_gambling_slotmachine_b",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_b_base_high/cas_prop_gambling_slotmachine_b_base_high",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_c/cas_prop_gambling_slotmachine_c",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_c_base_high/cas_prop_gambling_slotmachine_c_base_high",
		"units/pd2_dlc_casino/props/cas_prop_gambling_slotmachine_stand/cas_prop_gambling_slotmachine_b_base",
		"units/pd2_dlc_casino/props/cas_prop_gambling_stool_high/cas_prop_gambling_stool_high_a",
		"units/pd2_dlc_casino/props/cas_prop_gambling_stool_high/cas_prop_gambling_stool_high_b",
		"units/pd2_dlc_casino/props/cas_prop_gas_can/cas_prop_gas_can",
		"units/pd2_dlc_casino/props/cas_prop_gear/cas_prop_gear",
		"units/pd2_dlc_casino/props/cas_prop_gear_bag/cas_prop_gear_bag",
		"units/pd2_dlc_casino/props/cas_prop_guitar_case/cas_prop_guitar_case",
		"units/pd2_dlc_casino/props/cas_prop_hotel_cart_cleaning/cas_prop_hotel_cart_cleaning",
		"units/pd2_dlc_casino/props/cas_prop_hotel_cart_housekeeping/cas_prop_hotel_cart_housekeeping",
		"units/pd2_dlc_casino/props/cas_prop_hotel_cart_roomservice/cas_prop_hotel_cart_roomservice",
		"units/pd2_dlc_casino/props/cas_prop_int_bar_lamp/cas_prop_int_gambling_lamp_big_01",
		"units/pd2_dlc_casino/props/cas_prop_int_dinning_set/cas_prop_int_dinning_set_chair",
		"units/pd2_dlc_casino/props/cas_prop_int_dinning_set/cas_prop_int_dinning_set_table_glass_02",
		"units/pd2_dlc_casino/props/cas_prop_int_plant_small/cas_prop_int_plant_small",
		"units/pd2_dlc_casino/props/cas_prop_int_plant_tall/cas_prop_int_plant_tall",
		"units/pd2_dlc_casino/props/cas_prop_int_table/cas_prop_int_table_chair",
		"units/pd2_dlc_casino/props/cas_prop_lobby_barrier/cas_prop_lobby_barrier_a",
		"units/pd2_dlc_casino/props/cas_prop_lobby_barrier/cas_prop_lobby_barrier_b",
		"units/pd2_dlc_casino/props/cas_prop_lobby_barrier/cas_prop_lobby_barrier_c",
		"units/pd2_dlc_casino/props/cas_prop_lobby_barrier/cas_prop_lobby_barrier_d",
		"units/pd2_dlc_casino/props/cas_prop_lobby_couch_round/cas_prop_lobby_couch_round",
		"units/pd2_dlc_casino/props/cas_prop_lobby_counter/cas_prop_lobby_counter",
		"units/pd2_dlc_casino/props/cas_prop_lobby_luggage_cart/cas_prop_lobby_luggage",
		"units/pd2_dlc_casino/props/cas_prop_lobby_luggage_cart/cas_prop_lobby_luggage_cart",
		"units/pd2_dlc_casino/props/cas_prop_lobby_rose_tree/cas_prop_lobby_rose_tree",
		"units/pd2_dlc_casino/props/cas_prop_lobby_rose_vase/cas_prop_lobby_rose_vase",
		"units/pd2_dlc_casino/props/cas_prop_lobby_sign_hanging_wall/cas_prop_lobby_sign_hanging",
		"units/pd2_dlc_casino/props/cas_prop_lobby_sign_hanging_wall/cas_prop_lobby_sign_wall",
		"units/pd2_dlc_casino/props/cas_prop_lobby_statue/cas_prop_lobby_statue",
		"units/pd2_dlc_casino/props/cas_prop_locker/cas_prop_locker",
		"units/pd2_dlc_casino/props/cas_prop_lounge_chair/cas_prop_lounge_chair",
		"units/pd2_dlc_casino/props/cas_prop_moneycounter_set/cas_prop_moneycounter_table_04",
		"units/pd2_dlc_casino/props/cas_prop_moneycounter_set/cas_prop_moneycounter_table_05",
		"units/pd2_dlc_casino/props/cas_prop_moneycounter_set/cas_prop_moneycounter_table_06",
		"units/pd2_dlc_casino/props/cas_prop_number_box/cas_prop_number_box",
		"units/pd2_dlc_casino/props/cas_prop_pool_bar/cas_prop_pool_bar_wastebasket",
		"units/pd2_dlc_casino/props/cas_prop_power_socket/cas_prop_power_socket_static",
		"units/pd2_dlc_casino/props/cas_prop_powerbox/cas_prop_powerbox",
		"units/pd2_dlc_casino/props/cas_prop_rgbp_bottles/cas_prop_rgbp_bottles",
		"units/pd2_dlc_casino/props/cas_prop_rgbp_bottles/cas_prop_rgbp_bottles_half",
		"units/pd2_dlc_casino/props/cas_prop_roadflare/cas_prop_roadflare",
		"units/pd2_dlc_casino/props/cas_prop_security_computer/cas_prop_security_computer",
		"units/pd2_dlc_casino/props/cas_prop_security_door/cas_prop_security_door",
		"units/pd2_dlc_casino/props/cas_prop_sentry_gun_spawner/cas_prop_sentry_gun_spawner",
		"units/pd2_dlc_casino/props/cas_prop_terrace_bin/cas_prop_terrace_bin",
		"units/pd2_dlc_casino/props/cas_prop_terrace_table_set/cas_prop_terrace_chair",
		"units/pd2_dlc_casino/props/cas_prop_toillet/cas_toillet",
		"units/pd2_dlc_casino/props/cas_prop_urinal/cas_prop_urinal",
		"units/pd2_dlc_casino/props/cas_prop_vault_button/cas_prop_vault_button",
		"units/pd2_dlc_casino/props/cas_prop_vent/cas_prop_vent_shaft",
		"units/pd2_dlc_casino/props/cas_prop_vip_sofa/cas_prop_vip_sofa",
		"units/pd2_dlc_casino/props/cas_prop_vip_table/cas_prop_vip_table",
		"units/pd2_dlc_casino/props/cas_prop_water_hose/cas_prop_water_hose",
		"units/pd2_dlc_casino/props/cas_prop_whiteboard/cas_prop_casino_poster1",
		"units/pd2_dlc_casino/props/cas_prop_wine_cardboard_box_open/cas_prop_wine_cardboard_box",
		"units/pd2_dlc_casino/props/cas_prop_wine_cardboard_box_open/cas_prop_wine_cardboard_box_open",
		"units/pd2_dlc_casino/props/cas_secret_service_1_casino_poses/cas_secret_service_1_casino_dead_lie_2",
		"units/pd2_dlc_casino/props/cas_secret_service_1_casino_poses/cas_secret_service_1_casino_dead_lie_3",
		"units/pd2_dlc_casino/props/cas_secret_service_1_casino_poses/cas_secret_service_1_casino_dead_sit_1",
		"units/pd2_dlc_casino/props/cas_usb_key/cas_usb_key_data",
		"units/pd2_dlc_casino/vegetation/sfm_veg_bush_windmillpalm/sfm_veg_bush_windmillpalm_large",
		"units/pd2_dlc_casino/vegetation/sfm_veg_tree_canarypalm/sfm_veg_tree_canarypalm_large",
		"units/pd2_dlc_casino/vegetation/sfm_veg_tree_canarypalm/sfm_veg_tree_canarypalm_medium",
		"units/pd2_dlc_casino/vegetation/sfm_veg_tree_desertfanpalm/sfm_veg_tree_desertfanpalm_large",
		"units/pd2_dlc_casino/vegetation/sfm_veg_tree_desertfanpalm/sfm_veg_tree_desertfanpalm_medium",
		"units/pd2_dlc_casino/vegetation/sfm_veg_tree_desertfanpalm/sfm_veg_tree_desertfanpalm_small",
		"units/pd2_dlc_cro/lockpick_interactable/lockpick_interactable",
		"units/pd2_dlc_cro/sawblade_icon_1m_collision/sawblade_icon_1m_collision",
		"units/pd2_indiana/props/mus_prop_hallway_firealarm/mus_prop_hallway_firealarm",
		"units/pd2_mcmansion/props/mcm_bathroom_sink_mirror/mcm_prop_bathroom_sink_mirror",
		"units/pd2_mcmansion/props/mcm_prop_hallway_wall_lamp/mcm_prop_hallway_wall_lamp",
		"units/world/architecture/hospital/props/clipboard01/clipboard_paper",
		"units/world/architecture/street/decals/ground/decal_ground_grate4",
		"units/world/props/bank/money_wrap/money_wrap_single_bundle",
		"units/world/props/bank/money_wrap/money_wrap_single_bundle_active",
		"units/world/props/bank/paintings/suburbia_painting_25",
		"units/world/props/gym/gym_atlas/prop_gym_bench",
		"units/world/props/gym/gym_atlas/prop_gym_bench_press",
		"units/world/props/gym/gym_atlas/prop_gym_dumbellrack",
		"units/world/props/gym/stn_prop_fan_ceiling/stn_prop_fan_ceiling",
		"units/world/props/gym/stn_prop_gym_boxingbag/stn_prop_gym_boxing_bag",
		"units/world/props/office/airconditioner/airconditioner_01",
		"units/world/props/oil_stains_decal/oil_stains_decal_02",
		"units/world/props/oil_stains_decal/oil_stains_decal_03",
		"units/world/props/signs/cas_sign_flag_long_01",
		"units/world/props/signs/cas_sign_flag_long_03",
		"units/world/props/signs/cas_sign_flag_long_04",
		"units/world/props/signs/cas_sign_flag_long_05",
		"units/world/props/signs/cas_sign_flag_long_06",
	}
	local KIND = {
		100, 0, 0, 100, 302, 302, 100, 74, 74, 43, 0, 46, 46, 0, 0, 275, 275, 0, 0, 0, 0, 0, 0, 11, 11, 11, 98, 98, 247, 247, 98, 98, 247, 98, 98, 247, 98, 98, 0, 260,
		263, 263, 260, 0, 0, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 290, 0, 0, 0, 290, 290, 290, 290, 290, 290, 0, 290, 290, 0, 0, 290, 0, 0,
		0, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 112, 0, 0, 0, 112, 112, 112, 112, 112, 112, 0, 112, 112, 0, 0, 112, 0, 0, 0, 306, 306, 15,
		237, 238, 239, 240, 241, 242, 243, 244, 13, 13, 9, 92, 9, 9, 9, 9, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 9, 185, 245, 245, 245, 245, 245, 245, 245,
		245, 245, 245, 1, 1, 1, 1, 1, 25, 1, 25, 42, 42, 42, 42, 42, 42, 42, 1, 1, 1, 1, 1, 1, 1, 42, 1, 42, 1, 42, 1, 42, 42, 25, 42, 25, 0, 0, 0, 0,
		1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 42, 1, 1, 1, 1, 333, 1, 333, 1, 333, 1, 1, 333, 333, 1, 276, 277, 333, 1, 42, 42, 42, 42, 42, 42, 1, 1, 1, 1, 1,
		1, 1, 1, 1, 25, 1, 1, 42, 42, 1, 42, 42, 1, 25, 1, 1, 1, 1, 1, 1, 1, 42, 42, 333, 1, 333, 1, 276, 1, 333, 1, 333, 333, 1, 277, 1, 333, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
		1, 0, 0, 0, 0, 0, 27, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 333, 25, 333, 25, 333, 25, 333, 25, 333, 25, 333, 25, 333, 25, 333, 25, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 333, 25, 333, 25, 1,
		1, 1, 333, 25, 333, 25, 1, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1, 1, 8, 8, 8, 67, 68, 280, 280, 280, 280, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196,
		196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 196, 198, 198, 198, 198, 65, 65, 195, 0,
		0, 98, 98, 98, 98, 98, 98, 98, 98, 98, 0, 65, 211, 211, 165, 165, 165, 165, 165, 165, 165, 165, 165, 165, 165, 165, 165, 165, 165, 0, 155, 167, 153, 167, 153, 153, 156, 167, 167, 167,
		153, 153, 153, 153, 156, 153, 153, 153, 153, 153, 153, 167, 167, 153, 167, 153, 153, 153, 153, 153, 156, 153, 153, 167, 167, 167, 154, 153, 153, 153, 153, 153, 153, 156, 153, 153, 153, 167, 167, 151,
		151, 151, 151, 151, 151, 151, 151, 151, 151, 151, 151, 153, 153, 171, 171, 0, 171, 171, 0, 0, 0, 161, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166,
		166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164,
		164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 164, 153, 153, 156, 148, 153, 148, 164,
		154, 154, 167, 142, 142, 142, 142, 142, 142, 142, 142, 142, 161, 0, 171, 219, 219, 219, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 219, 219, 219, 219, 218, 219,
		219, 0, 219, 218, 218, 218, 146, 229, 229, 147, 146, 147, 153, 153, 152, 152, 153, 153, 277, 277, 0, 0, 0, 277, 277, 277, 277, 277, 0, 0, 277, 277, 277, 277, 277, 277, 277, 277, 277, 277,
		277, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 150, 174, 170, 333, 333, 333, 333, 333, 170, 333, 170, 333, 170, 170, 170, 167, 167, 333, 333, 0, 0, 175, 333, 333,
		333, 333, 333, 0, 333, 333, 333, 253, 254, 255, 256, 253, 254, 253, 0, 170, 170, 333, 333, 333, 333, 333, 333, 333, 333, 333, 333, 251, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 158, 170,
		170, 333, 170, 333, 170, 333, 333, 253, 252, 255, 0, 0, 253, 0, 256, 252, 253, 251, 256, 255, 283, 283, 283, 283, 283, 281, 282, 281, 281, 281, 276, 276, 276, 276, 276, 276, 276, 276, 0, 0,
		0, 143, 145, 145, 179, 146, 147, 98, 98, 98, 98, 143, 143, 179, 179, 146, 146, 146, 147, 145, 145, 179, 179, 179, 333, 333, 333, 333, 333, 333, 98, 98, 98, 98, 333, 333, 333, 333, 333, 333,
		333, 333, 333, 333, 333, 333, 65, 65, 144, 144, 98, 98, 98, 98, 333, 0, 0, 0, 0, 0, 98, 98, 98, 98, 0, 0, 0, 0, 0, 313, 313, 313, 313, 313, 313, 313, 313, 0, 313, 313,
		313, 313, 313, 0, 0, 0, 0, 0, 0, 0, 249, 249, 249, 249, 249, 249, 249, 249, 249, 249, 98, 98, 98, 98, 224, 0, 0, 0, 0, 0, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197,
		197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 197, 170, 0, 0, 99, 99, 99, 99, 333, 333, 333, 333, 221, 220, 171, 283, 171, 283, 171,
		171, 171, 171, 171, 171, 171, 171, 221, 221, 220, 220, 333, 171, 171, 174, 220, 149, 149, 221, 313, 313, 171, 171, 291, 98, 291, 98, 285, 286, 286, 286, 285, 333, 217, 217, 249, 249, 99, 99, 99,
		333, 333, 333, 333, 221, 220, 286, 286, 220, 221, 221, 220, 99, 99, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 273, 99, 281, 249, 249, 273, 273, 167,
		273, 159, 159, 159, 159, 159, 159, 159, 159, 159, 159, 159, 159, 159, 157, 157, 157, 159, 159, 157, 157, 0, 0, 0, 0, 0, 0, 0, 0, 160, 96, 167, 273, 273, 166, 211, 142, 142, 142, 142,
		207, 277, 277, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 289, 112, 112, 289, 289, 112, 0, 0, 0, 0, 290, 112, 0, 0, 0, 0, 0,
		0, 112, 290, 0, 0, 163, 165, 165, 163, 163, 165, 165, 165, 163, 165, 165, 165, 165, 165, 165, 163, 163, 165, 165, 165, 165, 165, 165, 165, 165, 0, 0, 112, 290, 0, 0, 168, 168, 169, 169,
		168, 168, 168, 168, 169, 168, 169, 0, 0, 0, 0, 0, 280, 280, 176, 279, 282, 282, 142, 142, 142, 142, 142, 142, 0, 0, 181, 180, 0, 0, 20, 333, 333, 61, 61, 61, 61, 61, 61, 61,
		61, 61, 61, 61, 61, 61, 61, 61, 318, 318, 317, 317, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 9,
		9, 9, 9, 9, 9, 0, 0, 0, 0, 0, 0, 12, 12, 12, 12, 12, 12, 0, 9, 9, 9, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 250, 7, 7, 25, 25, 25, 25,
		25, 1, 1, 1, 1, 25, 25, 25, 333, 333, 1, 1, 1, 1, 18, 18, 18, 18, 18, 18, 18, 209, 209, 209, 209, 209, 209, 209, 209, 209, 209, 209, 209, 209, 0, 0, 187, 309, 187, 309,
		0, 0, 214, 187, 214, 187, 214, 187, 214, 187, 309, 214, 193, 236, 193, 236, 315, 315, 309, 309, 309, 0, 0, 0, 0, 0, 0, 0, 0, 315, 236, 315, 193, 182, 183, 186, 329, 329, 186, 329,
		329, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 300, 299, 0, 0, 212, 17, 261, 257, 259, 260, 258, 262, 0, 0, 0, 0, 0, 0, 192,
		246, 194, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 248, 8, 8, 8, 8, 248, 8, 8, 8, 8, 248, 8, 8, 8, 8, 231, 231, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191,
		191, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 231, 231, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 191, 336, 336, 336, 336, 336,
		336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 336, 105, 110, 109, 111, 107, 109, 104, 108, 104, 105, 106, 110, 110, 109, 109, 110, 108, 107, 104, 109, 109, 110, 111, 54, 19, 19, 0, 312, 312,
		111, 101, 109, 109, 109, 110, 12, 12, 211, 211, 75, 75, 0, 311, 0, 227, 49, 0, 0, 0, 321, 319, 320, 0, 321, 0, 0, 0, 0, 0, 74, 74, 74, 74, 4, 4, 4, 20, 20, 20,
		20, 20, 304, 322, 83, 336, 53, 336, 51, 141, 173, 284, 178, 218, 284, 141, 178, 173, 307, 344, 304, 338, 322, 219, 342, 53, 83, 336, 287, 218, 173, 178, 285, 342, 287, 289, 277, 285, 286, 285,
		218, 289, 342, 336, 56, 322, 178, 277, 51, 304, 288, 83, 53, 336, 56, 51, 322, 304, 83, 173, 336, 336, 336, 336, 141, 53, 173, 284, 178, 284, 141, 178, 173, 218, 307, 15, 15, 15, 15, 20,
		20, 19, 19, 19, 210, 177, 177, 177, 177, 20, 20, 20, 20, 20, 290, 112, 284, 284, 284, 284, 284, 284, 189, 184, 184, 184, 0, 0, 162, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142, 142,
		142, 153, 156, 154, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 153, 162, 162, 162, 162, 162, 161, 161, 161, 161, 161, 161, 153, 153, 153, 153, 165, 165, 165,
		165, 165, 165, 165, 165, 165, 313, 313, 314, 143, 163, 163, 163, 163, 163, 163, 248, 171, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 171, 170, 145, 143, 159, 159, 159, 159,
		159, 159, 159, 247, 60, 60, 60, 60, 61, 61, 61, 61, 58, 59, 62, 63, 64, 62, 63, 64, 59, 58, 64, 62, 273, 21, 97, 225, 120, 225, 20, 20, 16, 75, 21, 97, 225, 120, 225, 20,
		20, 16, 75, 21, 97, 225, 120, 225, 20, 20, 16, 75, 21, 97, 225, 120, 225, 20, 20, 16, 75, 0, 0, 225, 0, 225, 20, 20, 16, 0, 0, 0, 0, 0, 0, 20, 20, 16, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 21, 97, 0, 0, 0, 20, 20, 16, 0, 82, 82, 82, 87, 87, 88, 91, 91, 1, 73, 40, 40, 340, 339, 341, 343, 297, 3, 73, 73, 52, 3, 297,
		297, 297, 3, 48, 48, 330, 330, 21, 202, 44, 44, 44, 76, 76, 76, 76, 76, 76, 82, 82, 82, 82, 82, 73, 39, 39, 39, 39, 277, 277, 37, 38, 38, 41, 38, 41, 37, 38, 51, 297,
		297, 228, 228, 16, 172, 112, 290, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 336, 191, 191, 191, 336, 336, 336, 336, 191, 191, 191, 191, 336,
		42, 1, 42, 42, 42, 42, 42, 42, 26, 26, 1, 26, 26, 26, 26, 1, 79, 79, 1, 1, 79, 1, 79, 1, 42, 42, 1, 42, 1, 42, 1, 42, 42, 1, 42, 42, 82, 82, 82, 87,
		87, 88, 91, 91, 1, 73, 40, 40, 340, 339, 341, 343, 297, 3, 73, 73, 52, 3, 297, 297, 297, 3, 48, 48, 330, 330, 21, 202, 44, 44, 44, 76, 76, 76, 76, 76, 76, 82, 82, 82,
		82, 82, 73, 39, 39, 39, 39, 277, 277, 37, 38, 38, 41, 38, 41, 37, 38, 51, 297, 297, 228, 228, 16, 172, 112, 290, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292, 292,
		292, 292, 292, 292, 292, 292, 336, 191, 191, 191, 336, 336, 336, 336, 191, 191, 191, 191, 336, 42, 1, 42, 42, 42, 42, 42, 42, 26, 26, 1, 26, 26, 26, 26, 1, 79, 79, 1, 1, 79,
		1, 79, 1, 42, 42, 1, 42, 1, 42, 1, 42, 42, 1, 42, 42, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 10, 10, 10, 10, 10, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
		10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
		10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
		10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
		10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
		10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 0, 10, 10, 0, 10, 10, 0, 10, 10, 0, 10, 10, 0, 10, 10, 0, 10, 10,
		0, 10, 10, 0, 10, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 10, 10, 10, 10, 0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 10, 10,
		10, 10, 10, 10, 10, 10, 200, 200, 200, 200, 200, 200, 200, 200, 0, 30, 30, 29, 34, 114, 31, 113, 34, 115, 117, 31, 34, 32, 325, 325, 325, 325, 325, 307, 325, 326, 325, 326, 325, 22,
		22, 130, 325, 22, 326, 22, 326, 0, 22, 132, 307, 325, 22, 0, 326, 308, 307, 0, 308, 314, 308, 308, 307, 0, 308, 308, 314, 308, 0, 308, 308, 314, 308, 308, 0, 308, 308, 314, 0, 308,
		0, 307, 0, 308, 307, 0, 307, 326, 0, 0, 0, 0, 0, 307, 0, 0, 0, 0, 23, 0, 22, 0, 0, 0, 0, 0, 307, 0, 0, 0, 307, 325, 307, 327, 307, 307, 327, 307, 22, 307,
		307, 131, 327, 325, 307, 23, 22, 327, 307, 200, 200, 0, 22, 0, 22, 0, 22, 22, 22, 0, 22, 132, 22, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 307, 0, 307, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 217, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 325, 0, 324, 0, 0, 0, 0, 0, 0, 0, 0,
		325, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30, 3, 118, 32, 32, 32, 116, 33, 34, 34, 29, 30, 30, 30, 30, 36, 35, 0, 0, 0, 0, 0, 0, 22,
		22, 20, 20, 0, 20, 20, 20, 32, 134, 134, 134, 134, 135, 134, 135, 134, 134, 135, 134, 135, 135, 135, 134, 134, 135, 135, 135, 135, 135, 134, 135, 134, 135, 134, 135, 134, 135, 134, 135, 134,
		135, 134, 135, 134, 134, 134, 134, 134, 134, 134, 135, 135, 135, 135, 135, 135, 135, 135, 134, 135, 134, 135, 134, 135, 134, 135, 134, 135, 134, 135, 135, 134, 135, 134, 135, 134, 135, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 135, 0, 134, 134, 0, 32, 201, 201, 0, 0, 0, 0, 145, 145, 143, 145, 143, 145, 0, 0, 0, 0, 0, 0,
		0, 0, 17, 17, 17, 17, 0, 0, 16, 16, 16, 16, 133, 0, 0, 0, 0, 0, 0, 323, 323, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 32, 0, 0, 0, 0, 0, 0, 0, 0,
		328, 328, 328, 0, 0, 0, 325, 325, 0, 0, 0, 0, 0, 0, 0, 0, 0, 217, 217, 0, 217, 217, 217, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 102, 102, 102, 102, 102, 102, 102, 102, 0, 0, 0, 0, 0, 0, 0, 102,
		102, 217, 217, 102, 217, 0, 89, 90, 90, 90, 90, 89, 89, 89, 90, 90, 0, 0, 0, 0, 89, 89, 89, 89, 24, 24, 24, 24, 24, 24, 0, 0, 24, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 22, 22, 22, 22, 22, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 0, 0, 0, 0, 24, 24, 24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 5, 5, 5, 5, 0, 0, 0, 0, 5, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 0, 0, 0, 0, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 9,
		9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9,
		9, 9, 0, 0, 0, 0, 0, 10, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 136, 136, 136, 136, 136, 136, 136, 136, 136, 136, 136, 136, 136, 136, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 308, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 226, 139, 139, 0, 139, 0, 139, 139, 1, 1, 0, 1, 1, 224, 1, 139, 1, 1, 0,
		0, 0, 139, 217, 1, 65, 65, 65, 65, 65, 65, 1, 66, 66, 66, 66, 66, 66, 66, 66, 66, 206, 206, 206, 206, 206, 206, 206, 206, 206, 1, 1, 0, 1, 0, 1, 0, 0, 1, 0,
		0, 217, 0, 139, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 6, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 95, 96, 199, 249, 249, 249, 249, 249, 249, 249, 0, 249, 249, 0, 0, 0, 347, 350, 350, 350, 0, 348, 348, 0, 347, 351, 351, 350, 347, 348, 0, 0, 349,
		0, 349, 94, 2, 2, 2, 0, 2, 2, 2, 2, 2, 217, 217, 217, 217, 217, 2, 2, 217, 205, 205, 205, 205, 205, 0, 0, 0, 205, 205, 205, 205, 205, 205, 205, 205, 205, 205, 205, 205,
		205, 205, 205, 205, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 6, 0, 0, 60, 60, 61, 61,
		61, 0, 137, 138, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 124, 125, 123, 126, 127, 122, 129, 128, 0, 0, 0, 0, 0, 0, 0, 0, 0, 61, 8, 8, 89, 89, 0, 0, 0, 0, 134, 0, 134, 282, 331, 335, 265, 265,
		264, 265, 265, 265, 265, 265, 265, 281, 264, 272, 272, 264, 264, 264, 265, 77, 103, 204, 77, 204, 103, 77, 204, 1, 1, 1, 344, 77, 204, 1, 344, 264, 335, 272, 272, 272, 272, 272, 331, 272,
		272, 272, 272, 77, 204, 1, 335, 346, 272, 272, 286, 69, 69, 103, 70, 103, 71, 103, 69, 70, 103, 344, 69, 272, 345, 272, 77, 204, 103, 77, 204, 1, 1, 103, 1, 103, 77, 204, 1, 103,
		345, 271, 344, 272, 286, 270, 69, 69, 69, 69, 69, 204, 71, 272, 286, 77, 335, 1, 272, 77, 211, 307, 55, 55, 334, 55, 282, 55, 334, 335, 331, 204, 232, 77, 296, 335, 77, 204, 1, 1,
		274, 317, 77, 204, 278, 1, 232, 293, 295, 317, 335, 1, 296, 274, 317, 77, 331, 1, 81, 317, 103, 204, 318, 77, 274, 335, 1, 318, 293, 290, 103, 298, 211, 345, 274, 335, 232, 84, 86, 204,
		77, 1, 274, 1, 77, 317, 77, 204, 70, 1, 317, 84, 335, 232, 335, 295, 317, 346, 334, 334, 1, 84, 55, 334, 334, 55, 204, 204, 77, 55, 77, 204, 55, 80, 1, 1, 77, 1, 307, 334,
		334, 278, 55, 55, 103, 334, 55, 55, 334, 55, 204, 55, 77, 335, 85, 1, 55, 55, 334, 290, 84, 77, 298, 344, 1, 335, 204, 77, 1, 272, 204, 346, 77, 84, 335, 1, 77, 204, 335, 1,
		232, 1, 1, 232, 271, 204, 77, 1, 80, 307, 334, 77, 55, 335, 55, 1, 335, 334, 335, 334, 55, 55, 298, 84, 317, 295, 317, 317, 80, 317, 344, 334, 70, 1, 335, 69, 55, 55, 318, 316,
		334, 69, 81, 70, 55, 298, 55, 84, 80, 317, 316, 204, 77, 1, 317, 274, 335, 84, 84, 317, 204, 77, 1, 317, 335, 84, 1, 317, 317, 80, 295, 317, 84, 335, 1, 84, 86, 80, 335, 307,
		290, 290, 305, 112, 112, 112, 112, 112, 290, 112, 290, 119, 203, 235, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 47, 47, 0, 0, 0, 0, 0, 336, 336,
		0, 140, 140, 0, 0, 0, 0, 0, 266, 312, 266, 312, 0, 0, 0, 0, 72, 72, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 222, 0, 0, 0, 0, 0, 0, 0, 0, 222, 0,
		0, 0, 0, 223, 0, 0, 0, 0, 0, 0, 223, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 277, 277, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 21, 21, 0, 0, 0, 0, 332, 0, 0, 0, 0, 0, 332, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16, 16, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 276, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		333, 333, 333, 0, 0, 0, 0, 10, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 140, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 209, 209, 187, 309, 309, 187, 209, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 218, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 310, 310, 310, 19, 19, 0, 0, 0, 0, 0, 0, 214, 214,
		214, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 333, 333, 0, 0, 276, 0, 0, 276, 0, 333, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 276, 0, 0, 0, 0, 0, 301, 301, 301, 93, 303, 93, 303, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 21,
		97, 225, 120, 225, 20, 20, 16, 75, 21, 97, 225, 120, 225, 20, 20, 16, 75, 248, 8, 8, 8, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 269, 266, 268, 191, 28, 267,
		269, 266, 268, 191, 28, 267, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0,
		0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257,
		259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258,
		262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0,
		261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260, 258, 262, 0, 0, 0, 261, 257, 259, 260,
		258, 262, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257,
		259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262,
		233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261,
		257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258,
		262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233,
		261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260,
		258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233,
		233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259,
		260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233,
		233, 233, 186, 329, 329, 186, 329, 329, 186, 329, 329, 186, 329, 329, 186, 329, 329, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258,
		262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233,
		261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 261, 257, 259, 260,
		258, 262, 233, 233, 233, 261, 257, 259, 260, 258, 262, 233, 233, 233, 208, 48, 48, 16, 208, 48, 48, 16, 121, 16, 121, 16, 121, 16, 121, 16, 121, 16, 121, 16, 208, 48, 48, 16, 208, 48,
		48, 16, 208, 48, 48, 16, 0, 0, 300, 299, 0, 27, 0, 0, 0, 0, 57, 0, 57, 0, 0, 57, 57, 57, 0, 0, 213, 1, 1, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0,
		1, 1, 1, 0, 0, 0, 0, 66, 66, 0, 0, 0, 0, 66, 66, 66, 0, 0, 0, 0, 0, 0, 0, 0, 0, 294, 0, 0, 0, 0, 0, 205, 206, 206, 206, 206, 206, 206, 0, 0,
		0, 0, 206, 206, 206, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 205, 205, 205, 205, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 27, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 57, 57, 57, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337,
		337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337,
		337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 27, 78, 290, 290, 290, 112, 112, 112, 78, 78, 0, 0, 66, 205, 206, 10, 337, 0, 0, 0, 337, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 188, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 337, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50, 50, 50, 50, 50, 50, 50, 50, 50,
		0, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 0, 0, 0, 50, 50, 50, 50, 50, 0, 0, 45, 45, 45, 45, 234, 230, 230, 230, 230, 215, 190, 190, 190, 190,
		190, 190, 190, 190, 216, 45, 45, 45, 45, 234, 230, 230, 230, 230, 215, 190, 190, 190, 190, 190, 190, 190, 190, 216,
	}
	-- This map load's state: its /box boxes (numbered from 1), a first corner waiting for its pair, what is hidden
	-- (by id), and the marks /unmark can undo, last first.
	S.marks = {boxes = {}, steps = {}, hidden = {}}
	local M = S.marks

	local function inside(box, p)
		return box[1][1] <= p.x and p.x <= box[2][1] and box[1][2] <= p.y and p.y <= box[2][2]
			and box[1][3] <= p.z and p.z <= box[2][3]
	end

	-- Why a unit at p stays: the protected box or this map load's /box it is inside; nil if none.
	local function kept_by(p)
		for n, box in ipairs(PROTECT) do
			if inside(box, p) then
				return "protected box " .. n
			end
		end
		for n, box in ipairs(M.boxes) do
			if inside(box, p) then
				return "your box " .. n
			end
		end
	end

	local function short(name)
		return name:match("[^/]+$") or name
	end

	-- Ids to the log, 20 a line.
	local function log_ids(label, ids)
		for i = 1, #ids, 20 do
			log("[GGC] " .. label .. ": " .. table.concat(ids, " ", i, math.min(i + 19, #ids)))
		end
	end

	-- The reply's note that hidden units keep their collision, once per map load.
	local function collision_note()
		if M.collision_said then
			return ""
		end
		M.collision_said = true
		return " Hidden units keep their collision."
	end

	-- First /box: corner 1, to the log only. Second: box N, saved for this map load, logged and replied. A third
	-- starts the next box.
	local function box_command(player)
		local p = player:position()
		if not M.corner then
			M.corner = {p.x, p.y, p.z}
			log(string.format("[GGC] box %d corner 1: %.1f %.1f %.1f", #M.boxes + 1, p.x, p.y, p.z))
			return nil
		end
		local a = M.corner
		M.corner = nil
		local box = {{math.min(a[1], p.x), math.min(a[2], p.y), math.min(a[3], p.z) - 100},
			{math.max(a[1], p.x), math.max(a[2], p.y), math.max(a[3], p.z) + 400}}
		M.boxes[#M.boxes + 1] = box
		local n = #M.boxes
		log(string.format("[GGC] box %d: %.1f %.1f %.1f %.1f %.1f %.1f", n, box[1][1], box[1][2], box[1][3],
			box[2][1], box[2][2], box[2][3]))
		return string.format("Box %d saved: x %.0f to %.0f, y %.0f to %.0f, z %.0f to %.0f. Nothing in it gets removed.",
			n, box[1][1], box[2][1], box[1][2], box[2][2], box[1][3], box[2][3])
	end

	-- The first unit with a level id on the view line within REACH, passing dynamic units (id 0) and what /mark hid
	-- (its collision stays, so the ray still meets it).
	local function unit_ahead(player)
		local hits = hits_ahead(player, REACH)
		for _, h in ipairs(hits) do
			local ud = alive(h.unit) and h.unit:unit_data()
			local id = ud and ud.unit_id
			if id and id ~= 0 and not M.hidden[id] then
				return h.unit, id
			end
		end
	end

	-- /mark (all false) and /mark all. Refused, nothing hidden: nothing ahead, a practice-map unit, or a unit inside a
	-- protected box or a /box.
	local function mark_command(player, all)
		local unit, id = unit_ahead(player)
		if not unit then
			return string.format("Mark: no unit ahead within %.0f m. Nothing hidden.", REACH / 100)
		end
		if id < FIRST then
			return string.format("Mark: id %d is a practice-map unit, not the copy. Nothing hidden.", id)
		end
		local kind = KIND[id - FIRST + 1] or 0
		local name = NAMES[kind] or "unknown"
		local p = unit:position()
		local why = kept_by(p)
		if why then
			return string.format("Mark: %s (id %d) is inside %s. Nothing hidden.", short(name), id, why)
		end
		if not all then
			unit:set_visible(false)
			M.hidden[id] = true
			M.steps[#M.steps + 1] = {what = string.format("%s (id %d)", short(name), id), units = {{id, unit}}}
			log(string.format("[GGC] mark: %d %s %.1f %.1f %.1f", id, name, p.x, p.y, p.z))
			return string.format("Hid %s (id %d). /unmark shows it again.%s", short(name), id, collision_note())
		end
		if kind == 0 then
			return string.format("Mark all: id %d is not in the list of copy units. Nothing hidden.", id)
		end
		-- The step goes in first, so what is hidden before a failure halfway can still be undone.
		local step = {what = "all " .. short(name), units = {}}
		M.steps[#M.steps + 1] = step
		local hid, skipped, missing = {}, {}, 0
		for i, k in ipairs(KIND) do
			local uid = FIRST + i - 1
			if k == kind and not M.hidden[uid] then
				local u = managers.worlddefinition:get_unit(uid)
				if not alive(u) then
					missing = missing + 1
				elseif kept_by(u:position()) then
					skipped[#skipped + 1] = uid
				else
					u:set_visible(false)
					M.hidden[uid] = true
					hid[#hid + 1] = uid
					step.units[#step.units + 1] = {uid, u}
				end
			end
		end
		log(string.format("[GGC] mark all: %s %d, %d skipped inside protected boxes or your boxes, %d not found",
			name, #hid, #skipped, missing))
		log_ids("mark all hid", hid)
		log_ids("mark all skipped", skipped)
		if #hid == 0 then
			table.remove(M.steps)
			return string.format("Mark all: no %s left to hide, %d skipped inside protected boxes or your boxes.",
				short(name), #skipped)
		end
		step.what = string.format("all %d %s", #hid, short(name))
		return string.format("Hid all %d %s, skipped %d inside protected boxes or your boxes. /unmark shows them again.%s",
			#hid, short(name), #skipped, collision_note())
	end

	-- Shows again what the last /mark or /mark all hid; each /unmark goes one further back.
	local function unmark_command()
		local step = table.remove(M.steps)
		if not step then
			return "Unmark: nothing hidden to show again."
		end
		local ids = {}
		for _, e in ipairs(step.units) do
			if alive(e[2]) then
				e[2]:set_visible(true)
			end
			M.hidden[e[1]] = nil
			ids[#ids + 1] = e[1]
		end
		log(string.format("[GGC] unmark: %s, %d unit%s", step.what, #ids, #ids == 1 and "" or "s"))
		log_ids("unmark showed", ids)
		return string.format("Shown again: %s. %d mark%s left to undo.", step.what, #M.steps, #M.steps == 1 and "" or "s")
	end

	local COMMANDS = {["/box"] = box_command, ["/mark"] = mark_command, ["/mark all"] = mark_command,
		["/unmark"] = unmark_command}

	local function run(message)
		local player = managers.player and managers.player:player_unit()
		if not (player and alive(player)) then
			return message .. ": no player unit, nothing done."
		end
		return COMMANDS[message](player, message == "/mark all")
	end

	-- The one chat line of a typed command: its reply (none for the first /box corner), or its error.
	local function hook_marks()
		if M.hooked or not ChatManager then
			return
		end
		M.hooked = true
		Hooks:PreHook(ChatManager, "send_message", "GGCPractice_marks_chat", function(self, channel_id, sender, message)
			if not COMMANDS[message] then
				return
			end
			local ok, text = pcall(run, message)
			if not ok then
				text = message .. " failed: " .. tostring(text)
			end
			if text then
				say(text)
			end
		end)
	end

	-- Hooked at the first mission element, as /pos is.
	Hooks:PostHook(base, "on_executed", "GGCPractice_marks_install", function(self)
		hook_marks()
	end)
end
-- Red practice (Jayden 2026-11-16, approved), default map only: the copy-TP buttons' sentries and poison rounds
-- (both rooms on either button since point 309), the two down drill buttons (point 310), and Running From Death
-- without the skill. At most one chat line per press; the details go to the BLT log.
local RFD = {increased_movement_speed = {1.3, 30}, swap_weapon_faster = {2, 30}, reload_weapon_faster = {2, 30}}
local RFD_LEVEL = "ggc_keypad"
local SHOT_TIMES = {5, 5.5, 6, 6.5}
local OTHER_ROOM_AFTER = 2   -- s: the other room's set after the pressed room's (point 309)
-- Point 309: per locker room, in the TP buttons' order (slot 1 guard_room_03, slot 2 guard_room_02), its sentry's
-- spot and yaw and its rounds' eye and aim (yaw, pitch).
local RED_ROOMS = {
	{tag = "locker03", room = "guard_room_03", sentry = {-375.7, 3098.6, 4701}, yaw = -51, eye = {-494.9, 2921.7, 4777.5}, aim = {-37.55, -9.77}},
	{tag = "locker02", room = "guard_room_02", sentry = {3125.17, 1747.96, 4701}, yaw = -144, eye = {2946.5, 1867.8, 4777.5}, aim = {-127.57, -9.55}},
}
local ROUND = "launcher_poison_arbiter"
local SENTRY_UNIT = "units/payday2/equipment/gen_equipment_sentry/gen_equipment_sentry"

local function current_level()
	local id = managers.job and managers.job.current_level_id and managers.job:current_level_id()
	return id or (Global.level_data and Global.level_data.level_id)
end

-- Running From Death for 30 s without the skill. While this map is the level being played, upgrade_value
-- reports the skill's three temporary upgrades as owned, at 30 s (the game's own last 10), so the game's
-- revive starts them and its readers return them. Nothing is written to Global or to the player's upgrades; the
-- wrapper exists only in this map's hook and asks for the level on every call, so another heist gets the game's
-- own values.
local function arm_rfd()
	if S.rfd_armed or not (PlayerManager and PlayerManager.upgrade_value) then
		return
	end
	S.rfd_armed = true
	local game_upgrade_value = PlayerManager.upgrade_value
	PlayerManager.upgrade_value = function(self, category, upgrade, default)
		if category == "temporary" and RFD[upgrade] and current_level() == RFD_LEVEL then
			return RFD[upgrade]
		end
		return game_upgrade_value(self, category, upgrade, default)
	end
	log("[GGC] Running From Death armed for " .. RFD_LEVEL .. ", current level " .. tostring(current_level()))
end
arm_rfd()

local function local_peer_id()
	local session = managers.network and managers.network:session()
	local peer = session and session:local_peer()
	return peer and peer:id()
end

-- The round's unit, picked the way ProjectileBase.throw_projectile picks it.
local function round_unit()
	local entry = tweak_data.blackmarket.projectiles[ROUND]
	return entry and (not Network:is_server() and entry.local_unit or entry.unit)
end

-- The game's throw refuses a round whose unit is not loaded, and only a loadout with these rounds loads it: load it
-- with the game's runtime loader (managers.dyn_resource, the way weapon parts load) and log what happened.
local function load_round(why)
	local ok, msg = pcall(function()
		local name = round_unit()
		if not name then
			return "this game build has no projectile " .. ROUND
		end
		local ids = Idstring(name)
		if PackageManager:has(Idstring("unit"), ids) then
			return name .. " already loaded"
		end
		managers.dyn_resource:load(Idstring("unit"), ids, DynamicResourceManager.DYN_RESOURCES_PACKAGE, function()
			log("[GGC] poison round unit " .. name .. " loaded: " .. tostring(PackageManager:has(Idstring("unit"), ids)))
		end)
		return "loading " .. name
	end)
	log("[GGC] poison rounds (" .. why .. "): " .. (ok and tostring(msg) or ("load failed: " .. tostring(msg))))
end

-- One map sentry per locker room (point 309): slot n's last sentry goes first if it still stands, the other room's
-- stays. Then the game's own spawn, called as a deploy calls it: owner the player, the local peer id, no equipment
-- check (that check is the network's count of deployables; the spawn itself never takes from the player's own
-- sentries).
local function place_sentry(n)
	local r = RED_ROOMS[n]
	local before = "none before"
	S.red_sentries = S.red_sentries or {}
	local old = S.red_sentries[n]
	S.red_sentries[n] = nil
	if old ~= nil then
		before = "the last one was gone"
		if alive(old) then
			local b = old:base()
			if b and b.remove then
				b:remove()
			else
				old:set_slot(0)
			end
			before = "removed the last one"
		end
	end
	local player = managers.player:player_unit()
	if not alive(player) then
		return false, before .. "; no player unit"
	end
	if not PackageManager:has(Idstring("unit"), Idstring(SENTRY_UNIT)) then
		return false, before .. "; the sentry unit is not loaded"
	end
	local unit = SentryGunBase.spawn(player, Vector3(r.sentry[1], r.sentry[2], r.sentry[3]), Rotation(r.yaw, 0, 0), local_peer_id() or 1, false)
	if not unit then
		return false, before .. "; the game's spawn returned nothing (no floor within 10 cm?)"
	end
	S.red_sentries[n] = unit
	-- Always shielded (Jayden 2026-11-19: "they need shields"). The game's spawn shields a sentry only when its owner has
	-- the sentry shield skill (sentrygunbase.lua: has_shield = PlayerSkill.has_skill("sentry_gun", "shield", owner),
	-- then setup runs enable_shield), so without the skill the map runs the same enable_shield itself.
	local b, shield, shielded = unit:base(), "shield not checked (no has_shield in this build)", true
	if b.has_shield and b.enable_shield then
		if b:has_shield() then
			shield = "shield from your skills"
		else
			b:enable_shield()
			shielded = b:has_shield()
			shield = shielded and "shield added by the map" or "NO shield (enable_shield found no shield_on sequence)"
		end
	end
	if b.post_setup then
		b:post_setup()
	end
	local p = unit:position()
	return shielded, string.format("%s; sentry at %.1f %.1f %.1f, %s", before, p.x, p.y, p.z, shield)
end

local function fire_round(r, n, press)
	local ok, fired, msg = pcall(function()
		local name = round_unit()
		if not (name and PackageManager:has(Idstring("unit"), Idstring(name))) then
			load_round(r.room .. " round " .. n)
			return false, "not fired, its unit is not loaded"
		end
		-- Jayden's /pos aim: yaw 0 faces +y, dir = (-sin yaw * cos pitch, cos yaw * cos pitch, sin pitch), in degrees.
		local yaw, pitch = r.aim[1], r.aim[2]
		local dir = Vector3(-math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch))
		local unit = ProjectileBase.throw_projectile(ROUND, Vector3(r.eye[1], r.eye[2], r.eye[3]), dir, local_peer_id())
		return true, unit and "fired" or "thrown, the game returned no unit (its time-cheat check, or a build that returns none)"
	end)
	if not ok then
		fired, msg = false, "failed: " .. tostring(fired)
	end
	log(string.format("[GGC] poison round %d of %s at +%.2f s: %s", n, r.room, now() - press.t, tostring(msg)))
	if not fired then
		press.problems[#press.problems + 1] = r.room .. " round " .. n .. " " .. tostring(msg)
	end
	press.left = press.left - 1
	if press.left == 0 and #press.problems > 0 then
		say("Sentries and poison rounds: " .. table.concat(press.problems, "; ") .. ". See the BLT log.")
	end
end

-- Point 309 (Jayden 2026-11-19, approved): either locker-room TP button places both rooms' sentries and fires both
-- sets of rounds. The pressed button's room (the one it teleports into) fires at SHOT_TIMES, the other room's set
-- OTHER_ROOM_AFTER s later: the game refuses a second round from one peer within the round's time_cheat (0.1 s,
-- ProjectileBase.check_time_cheat), and Jayden's build is proven only at 0.5 s spacing. Every set and round has its
-- own DelayedCalls id (an Add with an id that exists replaces that call). The press's one chat line, only on a
-- problem, comes with its last round and covers both sentries and both sets.
local function sentry_drill(tag)
	local press = {t = now(), problems = {}, left = 0}
	for n = 1, #RED_ROOMS do
		local r = RED_ROOMS[n]
		local ok, placed, msg = pcall(place_sentry, n)
		if not ok then
			placed, msg = false, "sentry failed: " .. tostring(placed)
		end
		log("[GGC] copy TP " .. tag .. ", " .. r.room .. " sentry: " .. tostring(msg))
		if not placed then
			press.problems[#press.problems + 1] = r.room .. " sentry: " .. tostring(msg)
		end
	end
	for _, r in ipairs(RED_ROOMS) do
		local after = r.tag == tag and 0 or OTHER_ROOM_AFTER
		for n, t in ipairs(SHOT_TIMES) do
			press.left = press.left + 1
			DelayedCalls:Add("GGCPoisonRound_" .. r.tag .. "_" .. n, t + after, function()
				fire_round(r, n, press)
			end)
		end
	end
end

local function player_damage()
	local unit = managers.player and managers.player:player_unit()
	if unit and alive(unit) then
		return unit:character_damage(), unit
	end
end

-- Point 344b (Jayden 2026-11-27: "when you press the button to die in locker room it should put you at last life not the
-- c4 exploding"). The lives as the game keeps them (playerdamage.lua): _revives starts at _lives_init (2 in a One Down
-- lobby) + additional_lives (PlayerDamage:_regenerated), each down takes one (_check_bleed_out), the last-life gray is
-- the environment controller's set_last_life, on while one or none is left, and the down that leaves none has no
-- bleed-out time: custody. The map writes them in three places only: a down drill press leaves the player on his last
-- life, a locker-room TP press of his own (the start of an attempt) puts them back to the spawn value with the gray off,
-- and the return from custody sets the gray to match the new unit's lives. A floor arming does not touch them.
local function lives_of(dmg)
	return Application:digest_value(dmg._revives, false)
end

local function write_lives(dmg, n)
	dmg._revives = Application:digest_value(n, true)
	if dmg._send_set_revives then
		dmg:_send_set_revives()
	end
end

-- The gray, by the game's own switch.
local function set_gray(on)
	local env = managers.environment_controller
	if not (env and env.set_last_life) then
		return "not set (this game build has no set_last_life)"
	end
	env:set_last_life(on)
	return on and "on" or "off"
end

-- A locker-room TP press: the lives the game gives at spawn, and the gray off.
local function lives_at_spawn(why)
	local ok, msg = pcall(function()
		local dmg = player_damage()
		if not (dmg and dmg._revives and dmg._lives_init) then
			return "no player unit, nothing written"
		end
		local before = lives_of(dmg)
		dmg._revives = Application:digest_value(dmg._lives_init + managers.player:upgrade_value("player", "additional_lives", 0), true)
		if dmg._send_set_revives then
			dmg:_send_set_revives(true)
		end
		return string.format("lives %s, back to %s as at spawn; last-life gray %s", tostring(before),
			tostring(lives_of(dmg)), set_gray(false))
	end)
	log("[GGC] lives (" .. why .. "): " .. (ok and tostring(msg) or ("failed: " .. tostring(msg))))
end

-- The return from custody: the game gave the new unit its lives (PlayerDamage:init runs replenish) and the old unit's
-- pre_destroy switched the gray off; the gray is set to match those lives, by the game's own rule.
local function gray_matches_lives(why)
	local ok, msg = pcall(function()
		local dmg = player_damage()
		if not (dmg and dmg._revives) then
			return "no player unit, nothing set"
		end
		local n = lives_of(dmg)
		return string.format("lives %s, last-life gray %s", tostring(n), set_gray(n <= 1))
	end)
	log("[GGC] lives (" .. why .. "): " .. (ok and tostring(msg) or ("failed: " .. tostring(msg))))
end

-- The same call as the second_wind branch above: the aced Second Wind team speed boost.
local function second_wind_boost()
	local peer_id = local_peer_id()
	if peer_id then
		managers.player:activate_synced_temporary_team_upgrade(peer_id, "temporary", "team_damage_speed_multiplier_received")
	end
end

-- At the revive and 10 more times 2.5 s apart: the 5 s boost lasts to 30 s after the revive.
local function keep_second_wind(left)
	local ok, err = pcall(second_wind_boost)
	if not ok then
		log("[GGC] down drill: Second Wind failed: " .. tostring(err))
	end
	if left > 0 then
		DelayedCalls:Add("GGCDownSecondWind", 2.5, function()
			keep_second_wind(left - 1)
		end)
	end
end

local function revive_step(run)
	local problems = {}
	if run.down ~= "downed" then
		problems[#problems + 1] = tostring(run.down)
	end
	local ok, err = pcall(function()
		local dmg = player_damage()
		if not dmg then
			problems[#problems + 1] = "no player to revive"
			return
		end
		-- Every press gets the full 30 s: clear what an earlier press left running, so the revive starts all three.
		local running = managers.player._temporary_upgrades and managers.player._temporary_upgrades.temporary
		if running then
			for upgrade in pairs(RFD) do
				running[upgrade] = nil
			end
		end
		dmg:revive()
		if dmg:need_revive() then
			problems[#problems + 1] = "still down after the revive"
		end
		-- Point 344b: no refill. He stays on his last life, the one the down left him; a down that took none (a skill or a
		-- mutator that keeps a down's life) is written down to it. The gray on, by the game's rule.
		if lives_of(dmg) > 1 then
			write_lives(dmg, 1)
		end
		run.downs = lives_of(dmg)
		run.gray = set_gray(run.downs <= 1)
		-- The game's revive starts them (playerdamage.lua); if an older revive does not, the map does.
		local by_map = {}
		for upgrade in pairs(RFD) do
			if not managers.player:has_activate_temporary_upgrade("temporary", upgrade) then
				managers.player:activate_temporary_upgrade("temporary", upgrade)
				by_map[#by_map + 1] = upgrade
			end
			if not managers.player:has_activate_temporary_upgrade("temporary", upgrade) then
				problems[#problems + 1] = upgrade .. " not active (level " .. tostring(current_level()) .. ")"
			end
		end
		run.rfd = #by_map == 0 and "started by the game's revive" or ("started by the map: " .. table.concat(by_map, ", "))
	end)
	if not ok then
		problems[#problems + 1] = "revive failed: " .. tostring(err)
	end
	-- Always: the flag back on, set directly so no chat line comes with it, and the hold off; but not while a floor's C4
	-- keeps the player open to damage (point 331c: until the next locker-room TP press or the return from custody).
	local dmg = player_damage()
	if dmg and dmg.set_invulnerable and not S.c4_open then
		pcall(dmg.set_invulnerable, dmg, true)
	end
	S.hold_immunity = nil
	keep_second_wind(10)
	log(string.format("[GGC] down drill: %s at %s; revived %.2f s after the press; downs %s, last-life gray %s; Running From Death %s; immunity %s",
		tostring(run.down), tostring(run.where), now() - run.t, tostring(run.downs), tostring(run.gray), tostring(run.rfd),
		tostring(dmg and dmg._invulnerable)))
	if #problems > 0 then
		say("Down drill: " .. table.concat(problems, "; ") .. ". See the BLT log.")
	else
		say("Down drill: revived. Second Wind and Running From Death for 30 s.")
	end
end

local function down_drill()
	local run = {t = now()}
	S.hold_immunity = now()   -- the immunity check leaves the flag alone for 10 s: the down and the revive
	DelayedCalls:Add("GGCDownDrill", 0.5, function()
		local ok, err = pcall(function()
			local dmg, unit = player_damage()
			if not (dmg and dmg.force_into_bleedout) then
				run.down = "no player to down"
				return
			end
			local p = unit:position()
			run.where = string.format("%.0f %.0f %.0f", p.x, p.y, p.z)
			-- Point 344b: no top-up. On his last life this down is his death: no bleed-out time, no revive, custody, as the
			-- C4 blast is on his last life. Above it the lives go down to 2 first, so the game's own down leaves him the
			-- last one with its gray, as after the one down a One Down lobby allows.
			run.before = lives_of(dmg)
			run.last = run.before <= 1
			if run.before > 2 then
				write_lives(dmg, 2)
			end
			dmg:set_invulnerable(false)
			dmg:force_into_bleedout(false)
			run.down = dmg:need_revive() and "downed" or "not downed (the game refused)"
			run.after = lives_of(dmg)
		end)
		if not ok then
			run.down = "down failed: " .. tostring(err)
		end
		if run.last then
			-- No revive hands the flag back, so the immunity check takes it over again now (the new unit's after custody).
			S.hold_immunity = nil
			log(string.format("[GGC] down drill: on the last life (lives %s): %s at %s, %.2f s after the press; lives now %s; no revive: custody",
				tostring(run.before), tostring(run.down), tostring(run.where), now() - run.t, tostring(run.after)))
			return
		end
		log(string.format("[GGC] down drill: %s at %s, %.2f s after the press; lives %s before the down, %s after", tostring(run.down),
			tostring(run.where), now() - run.t, tostring(run.before), tostring(run.after)))
		DelayedCalls:Add("GGCDownRevive", 3, function()
			revive_step(run)
		end)
	end)
end

-- Adhesive grenades on the craps tables (Jayden 2026-11-18: "on the locker room buttons spawn them in"): each press of
-- either copy-TP button throws sticky grenades down onto spots he read with /pos standing on the copy's
-- craps tables (z 4921.9; thrown from his eye height, 4996.9, so each lands where he stood). A real one sticks where
-- it lands and explodes 2.5 s later (tweak_data.projectiles.sticky_grenade.detonate_timer, current build). Thrown 3
-- degrees off vertical: the game builds the unit's rotation from the direction and straight up, which has no answer
-- for a direction straight down. One chat line only when something goes wrong.
local STICKY = "sticky_grenade"
-- Off from 2026-11-18 23:2x to 2026-11-19: the first throw crashed Jayden's game (access violation under
-- ProjectileBase:throw, projectilebase.lua:451 on his legacy build, called from StickyGrenade:throw:66 and
-- throw_projectile:965; the pcall cannot catch an engine crash). His diagnostic load (BLT log 2026-11-18 23:28, frag
-- equipped) found the sprint unit the only one of the four not loaded; the throw spawns it, and the crashed version
-- loaded only the grenade's own unit. Back on with load_sticky loading all four at map start and the throw refusing
-- while any is missing. If it ever crashes again, the cause is something else: switch this off first.
local STICKY_ENABLED = true
-- Jayden 2026-11-19: "remove the adhesive grenades for these 2 locations and keep the 2 others" (his /pos 414.5 -2161.5
-- and 419.8 -2802.3, spots 2 and 4 of his four): spots 1 and 3 stay.
local STICKY_SPOTS = {{411.7, -1802.8, 4996.9}, {417.4, -2483.8, 4996.9}}

-- Every unit the game's throw touches, logged and loaded if missing: the grenade itself and its "sprint", the piece
-- ProjectileBase:throw spawns beside every thrown grenade that has one (tweak sprint_unit; projectilebase.lua, the
-- World:spawn_unit after the push). Spawning a unit that is not loaded crashes the engine, and the first version only
-- made sure of the grenade's own unit: the likely cause of the crash of 2026-11-18 (not proven; the poison rounds
-- have no sprint unit and work). Returns how many units were still missing.
local function load_sticky(why)
	local ok, missing = pcall(function()
		local entry = tweak_data.blackmarket.projectiles[STICKY]
		if not entry then
			log("[GGC] adhesive grenades (" .. why .. "): this game build has no projectile " .. STICKY)
			return 99
		end
		local n = 0
		for _, key in ipairs({"unit", "local_unit", "unit_dummy", "sprint_unit"}) do
			local name = entry[key]
			if name then
				local ids = Idstring(name)
				if PackageManager:has(Idstring("unit"), ids) then
					log("[GGC] adhesive grenades (" .. why .. "): " .. key .. " already loaded")
				else
					n = n + 1
					log("[GGC] adhesive grenades (" .. why .. "): " .. key .. " NOT loaded, loading " .. name)
					managers.dyn_resource:load(Idstring("unit"), ids, DynamicResourceManager.DYN_RESOURCES_PACKAGE, function()
						log("[GGC] adhesive grenade " .. key .. " loaded: " .. tostring(PackageManager:has(Idstring("unit"), ids)))
					end)
				end
			end
		end
		log("[GGC] adhesive grenades (" .. why .. "): equipped throwable " .. tostring(managers.blackmarket:equipped_projectile())
			.. "; " .. n .. " of the grenade's units were missing")
		return n
	end)
	if not ok then
		log("[GGC] adhesive grenades (" .. why .. "): load failed: " .. tostring(missing))
		return 99
	end
	return missing
end

local function throw_stickies(which)
	if not STICKY_ENABLED then
		log("[GGC] adhesive grenades are switched off (" .. which .. ")")
		return
	end
	local ok, thrown, msg = pcall(function()
		if not tweak_data.blackmarket.projectiles[STICKY] then
			return false, "this game build has no adhesive grenade (" .. STICKY .. ")"
		end
		if load_sticky("press") > 0 then
			return false, "not thrown, some of the grenade's units were still loading; press the button again"
		end
		local dir, n = Vector3(0, 0.05, -1):normalized(), 0
		for _, s in ipairs(STICKY_SPOTS) do
			if ProjectileBase.throw_projectile(STICKY, Vector3(s[1], s[2], s[3]), dir, local_peer_id()) then
				n = n + 1
			end
		end
		return true, string.format("%d thrown down, the game returned %d units", #STICKY_SPOTS, n)
	end)
	if not ok then
		thrown, msg = false, "failed: " .. tostring(thrown)
	end
	log("[GGC] adhesive grenades on the craps tables (" .. which .. "): " .. tostring(msg))
	if not thrown then
		say("Adhesive grenades: " .. tostring(msg) .. ".")
	end
end

local function red_element(name)
	if name == "tp_locker03_pressed" then
		sentry_drill("locker03")
		throw_stickies("locker03 button")
	elseif name == "tp_locker02_pressed" then
		sentry_drill("locker02")
		throw_stickies("locker02 button")
	elseif name == "down_pressed" or name == "down2_pressed" then
		down_drill()
	elseif name == "red_practice_startup" then
		arm_rfd()
		log("[GGC] Running From Death " .. (S.rfd_armed and "armed" or "NOT armed (no PlayerManager)") .. ", level " .. tostring(current_level()))
		load_round("map start")
		load_sticky("map start")
	end
end

Hooks:PostHook(base, "on_executed", "GGCPractice_red", function(self)
	local name = self._editor_name
	if type(name) == "string" and self._values and self._values.enabled then
		local ok, err = pcall(red_element, name)
		if not ok then
			log("[GGC] red practice failed on " .. name .. ": " .. tostring(err))
		end
	end
end)
-- C4 extras, the hostage and the return from custody (points 331a-d and 344, Jayden 2026-11-27, approved), default
-- map only. 331a: 3 s after a floor explodes the host runs c4x_reset, a mission element that runs what c4_reset (a
-- locker-room TP press) runs; the craps tables stay blown. 331b: EHI's C4 timer and a waypoint on each charge when a
-- floor arms. 331c: from that arming to the next locker-room TP press or the return from custody the player can take
-- damage. 331d: each locker-room TP press puts back the copy's C4 bags a pickup emptied. 344: a tied civilian hostage in
-- the guard_room_03 copy, the return from custody onto the last locker-room TP landing spot, and Stockholm Syndrome
-- aced's once a heist set back on each locker-room TP press. It writes to the BLT log only, no chat line.
do
	-- Points 331b and 331c: per floor, keyed by its seq_C4_ACTIVATE_EXPLODE_SEQUENCE (run as its fourth charge is
	-- counted), the floor and the copy's plant points that element runs activate_explode_sequence on.
	local ARMED = {
		["c4_bottom_seq_C4_ACTIVATE_EXPLODE_SEQUENCE"] = {floor = "bottom", charges = {706026, 706027, 706028, 706029}},
		["c4_top_seq_C4_ACTIVATE_EXPLODE_SEQUENCE"] = {floor = "top", charges = {706045, 706046, 706047, 706048}},
	}
	-- Point 331a: per floor, keyed by its floor_exploded, the floor; c4x_reset runs RESET_AFTER s later.
	local EXPLODED = {["c4_bottom_floor_exploded"] = "bottom", ["c4_top_floor_exploded"] = "top"}
	local RESET_ID = 100173
	local RESET_AFTER = 3
	local C4_TIME = 5      -- s: EHI's time for C4 on a door (its lua/MissionDoor.lua), the plant points' own
	-- Point 331d: the copy's four C4 bags as built (copy id, locker room by the TP buttons' tags, the room's pickup
	-- trigger, spot, yaw) and the sequences copy_c4_bags runs on them.
	local BAG_UNIT = "units/pd2_dlc_casino/props/cas_pku_c4_no_attention/cas_pku_c4_no_attention"
	local BAGS = {
		{id = 702180, tag = "locker03", pickup = 100130, pos = {-324.9999, 3375, 4700}, yaw = -90},
		{id = 702181, tag = "locker03", pickup = 100130, pos = {100.0001, 2849.9999, 4700}, yaw = 0},
		{id = 702041, tag = "locker02", pickup = 100131, pos = {3400.0012, 1700.0007, 4700}, yaw = 180},
		{id = 702042, tag = "locker02", pickup = 100131, pos = {2875.0012, 1275.0001, 4700}, yaw = -90},
	}
	local BAG_SEQUENCES = {"state_vis_show", "state_interaction_enable"}
	-- Point 344.1: the hostage's spot and facing in the guard_room_03 copy, and civilians the real casino mission spawns,
	-- tried in this order.
	local HOSTAGE = {pos = {-824.9998, 4125, 4701}, yaw = 180}
	local HOSTAGE_UNITS = {
		"units/pd2_dlc_casino/characters/civ_male_casino_1/civ_male_casino_1",
		"units/pd2_dlc_casino/characters/civ_male_casino_2/civ_male_casino_2",
		"units/pd2_dlc_casino/characters/civ_male_business_casino_1/civ_male_business_casino_1",
		"units/pd2_dlc_casino/characters/civ_male_business_casino_2/civ_male_business_casino_2",
	}
	local HOSTAGE_AFTER = 5   -- s after map start, as the USB: the player unit is there by then
	-- Point 344.2: the locker-room TP presses and each one's landing spot and facing (its tp_*_teleport element), the
	-- teleport-to-spawn presses, and the map spawn.
	local TP_PRESSED = {tp_locker03_pressed = "locker03", tp_locker02_pressed = "locker02"}
	local SPAWN_PRESSED = {spawn_lr03_pressed = "lr03", spawn_lr02_pressed = "lr02"}
	local RETURN = {
		locker03 = {pos = {-824.9998, 3825, 4701}, yaw = 0},
		locker02 = {pos = {3850.0012, 2200.0013, 4701}, yaw = -90},
	}
	local SPAWN = {pos = {225, 108, -499}, yaw = 179}
	local LOGGED = {
		["c4x_reset"] = "C4 reset 3 s after a floor exploded (point 331a): both floors' counters 0, their one-shot triggers re-armed, plant points and wires hidden and shown plantable again in 0.5 s, concrete floors back to carpet; the craps tables stay blown",
	}
	S.c4_bags = {}           -- a bag's copy id -> the bag spawned in its place
	S.c4_bag_rows = {}       -- a spawned bag's unit key -> its row in BAGS

	local function report(what, ok, msg)
		log("[GGC] " .. what .. ": " .. (ok and tostring(msg) or ("failed: " .. tostring(msg))))
	end

	local function player_dmg()
		local unit = managers.player and managers.player:player_unit()
		local dmg = unit and alive(unit) and unit:character_damage()
		if dmg and dmg.set_invulnerable then
			return dmg
		end
	end

	-- Point 331c: the player open to damage from a floor's arming. While S.c4_open is set the immunity check leaves the
	-- flag alone (its hold at the top), and so does the down drill's revive.
	local function open_to_damage(row)
		S.c4_open = now()
		local ok, msg = pcall(function()
			local dmg = player_dmg()
			if not dmg then
				return "no player unit"
			end
			dmg:set_invulnerable(false)
			return "the player can take damage until the next locker-room TP press or the return from custody"
		end)
		report("C4 armed on the " .. row.floor .. " floor", ok, msg)
	end

	-- The end of that window: the flag back on, set directly as the down drill's revive sets it (no chat line); a down
	-- drill under way puts it back itself.
	local function immunity_back(why)
		local ok, msg = pcall(function()
			if S.hold_immunity and now() - S.hold_immunity < 10 then
				return "left to the down drill under way"
			end
			local dmg = player_dmg()
			if not dmg then
				return "no player unit"
			end
			dmg:set_invulnerable(true)
			return "immunity back on"
		end)
		report("C4 damage window closed (" .. why .. ")", ok, msg)
	end

	-- Point 331b: the calls EHI makes for C4 on a door (MissionDoor.lua, StartC4Sequence): the C4 timer, here one for the
	-- floor, and a waypoint on each charge, under EHI's own options. EHI absent, off or different: nothing shown, and the
	-- log says why.
	local function show_c4(row)
		local ok, msg = pcall(function()
			if not (EHI and EHI.Config and EHI.Icons and managers.ehi_tracker and managers.ehi_waypoint) then
				return "EHI is not loaded, nothing shown"
			end
			if not EHI.Config.ShowMissionTrackersOrWaypoints then
				return "EHI's mission trackers and waypoints are off in its options, nothing shown"
			end
			local icon = EHI.Icons.C4
			local hint = EHI.Hints and EHI.Hints.Explosion
			local done = {}
			if EHI.Config.ShowMissionTrackers and managers.ehi_tracker.AddTracker then
				managers.ehi_tracker:AddTracker({
					id = "GGCC4_" .. row.floor,
					time = C4_TIME,
					icons = { icon },
					hint = hint
				})
				done[#done + 1] = "the C4 timer"
			else
				done[#done + 1] = "no timer (EHI's mission trackers are off)"
			end
			if EHI.Config.ShowMissionWaypoints and managers.ehi_waypoint.AddWaypoint then
				local n = 0
				for _, id in ipairs(row.charges) do
					local unit = managers.worlddefinition:get_unit(id)
					if unit and alive(unit) then
						managers.ehi_waypoint:AddWaypoint(tostring(unit:key()), {
							time = C4_TIME,
							icon = icon,
							position = unit:position()
						})
						n = n + 1
					end
				end
				done[#done + 1] = n .. " of " .. #row.charges .. " waypoints"
			else
				done[#done + 1] = "no waypoints (EHI's mission waypoints are off)"
			end
			return string.format("%s, %s s, icon %s, hint %s", table.concat(done, ", "), tostring(C4_TIME),
				tostring(icon), tostring(hint))
		end)
		report("C4 in EHI, " .. row.floor .. " floor", ok, msg)
	end

	-- Point 331a: RESET_AFTER s after a floor explodes, c4x_reset, the reset a locker-room TP press runs; one timer a
	-- floor. Run on the host, where the mission runs (its elements reach the others from there).
	local function reset_later(floor)
		DelayedCalls:Add("GGCC4Reset_" .. floor, RESET_AFTER, function()
			local ok, msg = pcall(function()
				local element = managers.mission and managers.mission:get_element_by_id(RESET_ID)
				if not element then
					return "c4x_reset (" .. RESET_ID .. ") is not in the mission"
				end
				element:on_executed(managers.player and managers.player:player_unit())
				return "c4x_reset run"
			end)
			report("C4 reset " .. RESET_AFTER .. " s after the " .. floor .. " floor exploded", ok, msg)
		end)
	end

	-- Point 331d: whether a bag (the copy's, or the one spawned in its place) is still there.
	local function bag_there(row)
		local unit = S.c4_bags[row.id]
		if unit == nil and managers.worlddefinition then
			unit = managers.worlddefinition:get_unit(row.id)
		end
		return unit ~= nil and alive(unit)
	end

	-- Each locker-room TP press: a bag a pickup emptied (the game deletes it, MultipleEquipmentBagInteractionExt:
	-- sync_interacted) spawned again at its own spot and rotation, then shown and made interactable by the sequences
	-- copy_c4_bags runs on the copies. Never one whose unit no loaded package holds. The host's job.
	local function respawn_bags()
		local ok, msg = pcall(function()
			if not Network:is_server() then
				return "not the host, left to the host"
			end
			local ids = Idstring(BAG_UNIT)
			if not PackageManager:has(Idstring("unit"), ids) then
				return "the bag unit is not loaded, none spawned"
			end
			local done = {}
			for _, row in ipairs(BAGS) do
				if not bag_there(row) then
					local unit = World:spawn_unit(ids, Vector3(row.pos[1], row.pos[2], row.pos[3]), Rotation(row.yaw, 0, 0))
					if unit then
						S.c4_bags[row.id] = unit
						S.c4_bag_rows[tostring(unit:key())] = row
						local ran = {}
						for _, sequence in ipairs(BAG_SEQUENCES) do
							if unit:damage() and unit:damage():has_sequence(sequence) then
								unit:damage():run_sequence_simple(sequence)
								ran[#ran + 1] = sequence
							end
						end
						done[#done + 1] = string.format("%d (%s) back, %s", row.id, row.tag,
							#ran > 0 and table.concat(ran, " + ") or "no show sequence found")
					else
						done[#done + 1] = string.format("%d (%s): the spawn returned nothing", row.id, row.tag)
					end
				end
			end
			return #done > 0 and table.concat(done, "; ") or "all four still there"
		end)
		report("C4 bags (locker-room TP)", ok, msg)
	end

	-- A spawned bag has no editor id, so the mission's pickup triggers (they watch the four copies' load) never see it:
	-- its pickup runs its room's pickup trigger here, the same chain (Inspire 0.75 s later, the room's two charges).
	local function hook_bags()
		if S.c4_bags_hooked then
			return
		end
		local ext = rawget(_G, "MultipleEquipmentBagInteractionExt")
		if not (ext and type(ext.sync_interacted) == "function") then
			return
		end
		S.c4_bags_hooked = true
		Hooks:PreHook(ext, "sync_interacted", "GGCPractice_c4_bags", function(self, peer, player)
			local ok, msg = pcall(function()
				local row = self._unit and alive(self._unit) and S.c4_bag_rows[tostring(self._unit:key())]
				if not (row and Network:is_server()) then
					return nil
				end
				local element = managers.mission:get_element_by_id(row.pickup)
				if not element then
					return "its room's pickup trigger " .. row.pickup .. " is not in the mission"
				end
				element:on_executed(player or (peer and peer:unit()))
				return "a spawned bag (" .. row.tag .. ") picked up: its room's pickup trigger " .. row.pickup .. " run"
			end)
			if not ok or msg then
				report("C4 bag", ok, msg)
			end
		end)
		log("[GGC] C4 bags: a spawned bag's pickup is watched (MultipleEquipmentBagInteractionExt:sync_interacted)")
	end

	-- Point 344.1: the first civilian unit a loaded package holds (one no package holds is never spawned: that crashed
	-- the Diamond Store map's load).
	local function hostage_name()
		for _, name in ipairs(HOSTAGE_UNITS) do
			local ok, loaded = pcall(function()
				return PackageManager:has(Idstring("unit"), Idstring(name))
			end)
			if ok and loaded then
				return name
			end
			log("[GGC] hostage: " .. name .. (ok and " is not loaded" or (" not checked: " .. tostring(loaded))) .. ", skipped")
		end
	end

	-- A hostage the game counts (GroupAIStateBase:on_hostage_state's list, the one trades take hostages from).
	local function is_hostage(unit)
		local gs = managers.groupai and managers.groupai:state()
		local key = unit:key()
		for _, k in ipairs(gs and gs.all_hostages and gs:all_hostages() or {}) do
			if k == key then
				return true
			end
		end
		return false
	end

	-- Keeps a civilian down until its tie: the surrender logic lets one whose submission meter reads 0 stand up and
	-- leave within 1/8 s (CivilianLogicSurrender.queued_update); an intimidation aura holds the meter at its top
	-- (_update_enemy_detection), and so does this.
	local function hold_down(brain)
		local data = brain._logic_data and brain._logic_data.internal_data
		if data and data.submission_max then
			data.submission_meter = data.submission_max
		end
	end

	-- The tie a player's cable tie makes (IntimitateInteractionExt:interact): CopBrain:on_tied(player, false, not
	-- Stockholm Syndrome), i.e. CivilianLogicSurrender.on_tied, on a civilian down on its knees; again once a second,
	-- `left` more times, while the game refuses it.
	local function tie_later(unit, delay, left)
		DelayedCalls:Add("GGCHostageTie", delay, function()
			local ok, msg = pcall(function()
				local damage = alive(unit) and unit:character_damage()
				if not damage or damage:dead() then
					return "gone before its tie"
				end
				local brain = unit:brain()
				if brain:is_tied() then
					return "tied already"
				end
				local player = managers.player:player_unit()
				if player and alive(player) then
					if brain.is_current_logic and not brain:is_current_logic("surrender") then
						brain:set_logic("surrender")
					end
					hold_down(brain)
					brain:on_tied(player, false, not managers.player:has_category_upgrade("player", "super_syndrome"))
					if brain:is_tied() then
						return string.format("tied; a hostage the game counts: %s (hostages %s)", tostring(is_hostage(unit)),
							tostring(managers.groupai:state():hostage_count()))
					end
				end
				if left <= 0 then
					return "NOT tied: the game refused the tie every time"
				end
				hold_down(brain)
				brain:action_request({type = "act", body_part = 1, variant = "drop"})
				tie_later(unit, 1, left - 1)
			end)
			if not ok or msg then
				report("hostage", ok, msg)
			end
		end)
	end

	-- Point 344a: how many other players this game's session holds (its peers, the local one left out).
	local function other_players()
		local session = managers.network and managers.network:session()
		local me = session and session.local_peer and session:local_peer()
		local n = 0
		for _, peer in pairs(session and session.peers and session:peers() or {}) do
			if peer ~= me then
				n = n + 1
			end
		end
		return n
	end

	-- Point 344.1: one civilian hostage, tied, on a free floor spot of the guard_room_03 copy, spawned as the game's
	-- ElementSpawnCivilian makes one (the unit, then the non-combatant team), from a loaded package only, put down as an
	-- intimidated civilian goes (CivilianLogicSurrender's panic and drop, without the clamp to the navigation graph: the
	-- copy is 50 m above the level's nav data) and tied 1.5 s later. A hostage that still is one, or whose tie is under
	-- way, is kept; a dead one is left lying; one that is neither, and not being traded, is taken away first. The host's
	-- job.
	local function spawn_hostage(why, tries)
		local ok, msg = pcall(function()
			if not Network:is_server() then
				return "not the host, left to the host"
			end
			local gs = managers.groupai and managers.groupai:state()
			if not (gs and gs.is_AI_enabled and gs:is_AI_enabled()) then
				return "the AI is off in this level, no hostage"
			end
			-- Point 344a: only this game loads the casino civilian on demand, and a spawn reaching a game that has not loaded
			-- the unit can crash that game, so the hostage is for a game alone in its lobby.
			local others = other_players()
			if others > 0 then
				return string.format("%d other player%s in the lobby, no hostage: only this game loads the casino civilian (point 344a)",
					others, others == 1 and "" or "s")
			end
			local old = S.hostage
			if old ~= nil and alive(old) then
				if is_hostage(old) or now() - (S.hostage_t or 0) < 8 then
					return "the hostage is still there (or its tie under way), kept"
				end
				local dead = old:character_damage() and old:character_damage():dead()
				local old_brain = old:brain()
				local trading = old_brain and old_brain.is_current_logic and old_brain:is_current_logic("trade")
				if not dead and not trading then
					old:set_slot(0)
				end
			end
			S.hostage = nil
			local player = managers.player and managers.player:player_unit()
			if not (player and alive(player)) then
				return nil
			end
			local name = hostage_name()
			local first = HOSTAGE_UNITS[1]
			local loading = S.hostage_load ~= nil and (S.hostage_load[first] == "loading"
				or S.hostage_load[first .. "_husk"] == "loading")
			if not name then
				if loading then
					S.hostage_wait = why
					return first .. " still loading: the hostage spawns once its load is done"
				end
				return "none of the civilian units is loaded, no hostage"
			end
			-- Point 344a: the unit its network spawn names (its file's remote_unit) must be loaded too.
			local husk_ok, husk = pcall(function()
				return PackageManager:has(Idstring("unit"), Idstring(name .. "_husk"))
			end)
			if not (husk_ok and husk) then
				if loading then
					S.hostage_wait = why
					return name .. " loaded, its husk still loading: the hostage spawns once its load is done"
				end
				return name .. " loaded but not its husk (the unit its network spawn names"
					.. (husk_ok and "" or ("; not checked: " .. tostring(husk))) .. "), no hostage"
			end
			local levels = tweak_data.levels
			local team = levels and levels.get_default_team_ID and levels:get_default_team_ID("non_combatant") or "neutral1"
			local team_data = gs.team_data and gs:team_data(team)
			if not team_data then
				return "no team " .. tostring(team) .. " in this level, no hostage"
			end
			local p = HOSTAGE.pos
			local unit = World:spawn_unit(Idstring(name), Vector3(p[1], p[2], p[3]), Rotation(HOSTAGE.yaw, 0, 0))
			if not unit then
				return "the spawn of " .. name .. " returned nothing"
			end
			S.hostage = unit
			S.hostage_t = now()
			unit:movement():set_team(team_data)
			local brain = unit:brain()
			brain:set_logic("surrender")
			hold_down(brain)
			brain:action_request({type = "act", body_part = 1, variant = "panic"})
			brain:action_request({type = "act", body_part = 1, variant = "drop"})
			tie_later(unit, 1.5, 5)
			return string.format("%s spawned at %s %s %s facing yaw %s, its tie in 1.5 s", name, tostring(p[1]),
				tostring(p[2]), tostring(p[3]), tostring(HOSTAGE.yaw))
		end)
		if ok and msg == nil then
			if tries > 0 then
				DelayedCalls:Add("GGCHostageSpawn", 2, function()
					spawn_hostage(why, tries - 1)
				end)
				return
			end
			msg = "no player unit, no hostage"
		end
		report("hostage (" .. why .. ")", ok, msg)
	end

	-- Point 344a: the end of a hostage unit's load (the loader's callback): logged, and a spawn that found the unit still
	-- loading runs again once the unit and its husk are both in.
	local function hostage_unit_loaded(unit_name, ids, status)
		local loaded = PackageManager:has(Idstring("unit"), ids)
		S.hostage_load[unit_name] = loaded and "loaded" or "NOT loaded"
		log("[GGC] hostage unit " .. unit_name .. " loaded: " .. tostring(loaded) .. " (the loader said " .. tostring(status) .. ")")
		local first, wait = HOSTAGE_UNITS[1], S.hostage_wait
		if wait and S.hostage_load[first] == "loaded" and S.hostage_load[first .. "_husk"] == "loaded" then
			S.hostage_wait = nil
			DelayedCalls:Add("GGCHostageSpawn", 0.5, function()
				spawn_hostage(wait .. ", then its unit loaded", 10)
			end)
		end
	end

	-- Point 344a: no package this map loads holds a casino civilian (Jayden's log 2026-11-27: each of HOSTAGE_UNITS "is
	-- not loaded, skipped", at map start and at every locker-room TP press), and the real heist's own package
	-- (packages/kenaz, levelstweakdata.lua) was one of the three suspects when a load of this map hung (2026-11-02, the
	-- note at PACKAGES). So at map start the first of them and its husk are loaded on demand by the game's runtime loader,
	-- the way the game loads a player's outfit units (networkpeer.lua, NetworkPeer:_reload_outfit) and this map loads the
	-- adhesive grenades' units: one call per unit, the unit's own files coming with it. The spawn still waits until
	-- PackageManager:has says the unit is loaded.
	local function load_hostage(why)
		-- SWITCHED OFF 2026-11-27 23:15 (Jayden: "when i restart ... the load is infinite"). On his build this load never
		-- finishes: his log has "still loading" on both loads and no "loaded" line. The game waits for every on-demand
		-- load before a level may close or start (DynamicResourceManager:is_ready_to_close, "loading temp"), so the one
		-- left unfinished made the restart load forever. No hostage until a civilian can be had another way.
		if true then
			log("[GGC] hostage unit (" .. why .. "): the on-demand load is switched off (it never finished and hung restarts); no hostage")
			return
		end
		if S.hostage_load then
			return
		end
		S.hostage_load = {}
		local ok, msg = pcall(function()
			if not (managers.dyn_resource and DynamicResourceManager and DynamicResourceManager.DYN_RESOURCES_PACKAGE) then
				return "this game build has no runtime loader (managers.dyn_resource), nothing loaded"
			end
			local name, parts = HOSTAGE_UNITS[1], {}
			for _, unit_name in ipairs({name, name .. "_husk"}) do
				local ids = Idstring(unit_name)
				if PackageManager:has(Idstring("unit"), ids) then
					S.hostage_load[unit_name] = "loaded"
					parts[#parts + 1] = unit_name .. " already loaded"
				else
					S.hostage_load[unit_name] = "loading"
					parts[#parts + 1] = "loading " .. unit_name
					managers.dyn_resource:load(Idstring("unit"), ids, DynamicResourceManager.DYN_RESOURCES_PACKAGE, function(status)
						local cb_ok, cb_msg = pcall(hostage_unit_loaded, unit_name, ids, status)
						if not cb_ok then
							log("[GGC] hostage unit " .. unit_name .. ": the end of its load failed: " .. tostring(cb_msg))
						end
					end)
				end
			end
			return table.concat(parts, "; ")
		end)
		report("hostage unit (" .. why .. ")", ok, msg)
	end

	-- Point 344.2: the way back from custody. A trade, normal or Stockholm Syndrome aced's (TradeManager:criminal_respawn,
	-- at the traded hostage's or the trading player's spot), and the automatic respawn
	-- (IngameWaitingForRespawnState.request_player_spawn) all bring the player back as a new unit through
	-- PlayerManager:spawned_player. A new unit after the first is a return from custody: 0.1 s later it is moved, as the
	-- respawn button moves the player (managers.player:warp_to), onto the landing spot and facing of the last locker-room
	-- TP button he pressed, or onto the map spawn if he pressed none since map start or a teleport-to-spawn button after
	-- it. The C4 damage window (point 331c) ends here.
	local function back_from_custody()
		local to = S.return_to and RETURN[S.return_to] or SPAWN
		local where = S.return_to and ("the " .. S.return_to .. " TP landing spot") or "the map spawn"
		S.c4_open = nil
		immunity_back("return from custody")
		DelayedCalls:Add("GGCCustodyReturn", 0.1, function()
			local ok, msg = pcall(function()
				local player = managers.player and managers.player:player_unit()
				if not (player and alive(player)) then
					return "no player unit to move"
				end
				local from = player:position()
				managers.player:warp_to(Vector3(to.pos[1], to.pos[2], to.pos[3]), Rotation(to.yaw, 0, 0))
				local at = player:position()
				return string.format("moved from %.0f %.0f %.0f to %s, now at %.0f %.0f %.0f, facing yaw %s", from.x, from.y,
					from.z, where, at.x, at.y, at.z, tostring(to.yaw))
			end)
			report("return from custody", ok, msg)
			gray_matches_lives("return from custody")
		end)
	end

	local function hook_custody()
		if S.custody_hooked or not (PlayerManager and type(PlayerManager.spawned_player) == "function") then
			return
		end
		S.custody_hooked = true
		local first = managers.player and managers.player:player_unit()
		S.player_key = first and alive(first) and tostring(first:key()) or nil
		Hooks:PostHook(PlayerManager, "spawned_player", "GGCPractice_custody_return", function(self, id, unit)
			local ok, err = pcall(function()
				if id ~= 1 or not (unit and alive(unit)) or not in_this_level() then
					return
				end
				local key = tostring(unit:key())
				local returning = S.player_key ~= nil and S.player_key ~= key
				S.player_key = key
				if returning then
					back_from_custody()
				end
			end)
			if not ok then
				log("[GGC] return from custody failed: " .. tostring(err))
			end
		end)
		log("[GGC] return from custody: PlayerManager:spawned_player watched (player now " .. tostring(S.player_key) .. ")")
	end

	-- Point 344.3: Stockholm Syndrome aced works once a heist: PlayerManager:check_skills sets _super_syndrome_count to
	-- upgrade_value("player", "super_syndrome") (1) at level load, each use takes one off (change_stockholm_syndrome_count,
	-- playeractionstockholmsyndrometrade.lua), and at 0 custody offers none. Each locker-room TP press sets it back as
	-- check_skills does. A self-trade the game never finished (only a traded hostage that walks off finishes one,
	-- coplogictrade.lua) would refuse the next as a trade in progress: with nobody in custody and no trade on, the press
	-- finishes it.
	local function reset_stockholm()
		local ok, msg = pcall(function()
			local pm = managers.player
			if not (pm and pm.has_category_upgrade and pm.upgrade_value) then
				return "no PlayerManager"
			end
			if not pm:has_category_upgrade("player", "super_syndrome") then
				return "not aced (no super_syndrome upgrade), nothing to set back"
			end
			local before = pm._super_syndrome_count
			pm._super_syndrome_count = pm:upgrade_value("player", "super_syndrome")
			local text = string.format("uses left %s, set back to %s", tostring(before), tostring(pm._super_syndrome_count))
			local trade = managers.trade
			if trade and Network:is_server() and (trade._stockholm_syndrome or trade._trade_complete == false) then
				local waiting = trade.num_in_trade_queue and trade:num_in_trade_queue() or 0
				local busy = (trade.is_trading and trade:is_trading()) or (trade.trade_in_progress and trade:trade_in_progress())
				if waiting == 0 and not busy and trade.trade_complete then
					trade:trade_complete()
					text = text .. "; an unfinished self-trade finished"
				else
					text = text .. "; a trade is on, left alone"
				end
			end
			return text
		end)
		report("Stockholm Syndrome (locker-room TP)", ok, msg)
	end

	-- A press counts for where he comes back only when it is his own: another player's (a husk) leaves it as it was.
	local function by_other(instigator)
		local b = instigator and alive(instigator) and instigator:base()
		return b and b.is_husk_player and true or false
	end

	local function c4x_element(name, instigator)
		hook_bags()
		hook_custody()
		if ARMED[name] then
			open_to_damage(ARMED[name])
			show_c4(ARMED[name])
		elseif EXPLODED[name] then
			if Network:is_server() then
				reset_later(EXPLODED[name])
			end
		elseif TP_PRESSED[name] then
			if not by_other(instigator) then
				S.return_to = TP_PRESSED[name]
				lives_at_spawn("locker-room TP press")
			end
			local was_open = S.c4_open
			S.c4_open = nil
			if was_open then
				immunity_back("locker-room TP press")
			end
			respawn_bags()
			spawn_hostage("locker-room TP press", 0)
			reset_stockholm()
		elseif SPAWN_PRESSED[name] then
			if not by_other(instigator) then
				S.return_to = nil
				log("[GGC] teleport-to-spawn button (" .. SPAWN_PRESSED[name] .. "): a return from custody goes to the map spawn")
			end
		elseif name == "red_practice_startup" then
			load_hostage("map start")
			DelayedCalls:Add("GGCHostageSpawn", HOSTAGE_AFTER, function()
				spawn_hostage("map start", 10)
			end)
		end
		if LOGGED[name] then
			log("[GGC] " .. LOGGED[name])
		end
	end

	pcall(hook_bags)
	pcall(hook_custody)
	-- Hooked like the red practice: every enabled mission element, by its editor name (and who ran it).
	Hooks:PostHook(base, "on_executed", "GGCPractice_c4x", function(self, instigator)
		local name = self._editor_name
		if type(name) == "string" and self._values and self._values.enabled then
			local ok, err = pcall(c4x_element, name, instigator)
			if not ok then
				log("[GGC] C4 extras block failed on " .. name .. ": " .. tostring(err))
			end
		end
	end)
end
-- C4 on the copy's weak floors (point 331, Jayden 2026-11-27, approved), default map only. Mission elements watch the
-- copy's C4 bags, count each floor's charges, run the real detonation chain on the copy's ids and reset it on either
-- locker-room TP press. This block gives the Inspire boost, places the crew's charges and keeps an effect that is not
-- loaded from being spawned. It writes to the BLT log only, no chat line.
do
	-- Per locker room (the TP buttons' tags): the copy's plant points a C4 pickup there places charges on, one a floor.
	local PLACED = {
		locker03 = {706047, 706028},
		locker02 = {706048, 706029},
	}
	local PICKUPS = {c4_pickup_locker03 = "locker03", c4_pickup_locker02 = "locker02"}
	-- Per floor, keyed by its fourth-charge element: its explosion and play-effect elements and the effect file each
	-- spawns.
	local EFFECTS = {
		["c4_bottom_C4_planted_counter_4"] = {{id = 100149, effect = "effects/particles/equipment/c4_bank/c4_explosion"}, {id = 100150, effect = "effects/payday2/particles/explosions/c4_wall_explosion"}},
		["c4_top_C4_planted_counter_4"] = {{id = 100167, effect = "effects/particles/equipment/c4_bank/c4_explosion"}, {id = 100168, effect = "effects/payday2/particles/explosions/c4_wall_explosion"}},
	}
	local LOGGED = {
		["c4_reset"] = "C4 reset (locker-room TP): both floors' counters 0, their one-shot triggers re-armed, plant points and wires hidden and shown plantable again in 0.5 s, concrete floors back to carpet; blown craps tables stay; emptied C4 bags come back (point 331d)",
		["c4_bottom_C4_planted_counter_4"] = "C4: all four charges on the bottom floor, activate_explode_sequence run (the C4 timer is the plant points' own)",
		["c4_bottom_floor_exploded"] = "C4: the bottom floor exploded: point_explosion_001, big hole, its two craps tables, both floors' plant points hidden",
		["c4_top_C4_planted_counter_4"] = "C4: all four charges on the top floor, activate_explode_sequence run (the C4 timer is the plant points' own)",
		["c4_top_floor_exploded"] = "C4: the top floor exploded: point_explosion_001, big hole, its two craps tables, both floors' plant points hidden",
	}

	-- Point 331.1: the boost a teammate's Inspire shout gives. The shout sends the player long_dis_interaction with
	-- amount 1 (playerstandard.lua); the boost is PlayerMovement:on_morale_boost, called here as the game calls it, so
	-- its values and time are the game's own (tweak_data.upgrades.morale_boost_*). The mission runs c4_inspire after
	-- the pickup.
	local function inspire()
		local ok, msg = pcall(function()
			local player = managers.player and managers.player:player_unit()
			if not (player and alive(player)) then
				return "no player unit, no boost"
			end
			local movement = player:movement()
			if not (movement and movement.on_morale_boost) then
				return "this game build has no PlayerMovement:on_morale_boost, no boost"
			end
			movement:on_morale_boost(player)
			local boost = movement.morale_boost and movement:morale_boost()
			local up = tweak_data.upgrades or {}
			return string.format("boost on: speed x%s, reload x%s, suppression x%s, %s s",
				tostring(boost and boost.move_speed_bonus), tostring(boost and boost.reload_speed_bonus),
				tostring(boost and boost.suppression_resistance), tostring(up.morale_boost_time))
		end)
		log("[GGC] C4 pickup, Inspire: " .. (ok and tostring(msg) or ("failed: " .. tostring(msg))))
	end

	-- Point 331.2: one plant point put in the state a teammate's plant leaves it in on the host
	-- (UseInteractionExt:sync_interacted): its interaction off, then its own "interact" sequence, which the floor's
	-- mission counts like any plant. None of your C4 is used. A point that is not plantable now (planted already, or
	-- hidden) is left alone, as the game leaves it.
	local function place_one(id, player)
		local unit = managers.worlddefinition:get_unit(id)
		if not alive(unit) then
			return "not in the level"
		end
		local ext = unit:interaction()
		if not ext then
			return "has no interaction, left alone"
		end
		local tweak = ext._tweak_data or {}
		if not ext:active() and not tweak.sync_not_active then
			return "not plantable now (planted or hidden), left alone"
		end
		if not tweak.persists_on_synced_interaction then
			ext:remove_interact()
			ext:set_active(false)
		end
		if not unit:damage() then
			return "interaction off, but no damage extension to run its interact sequence"
		end
		unit:damage():run_sequence_simple("interact", {unit = player})
		return "placed"
	end

	local function place(tag)
		local player = managers.player and managers.player:player_unit()
		local done = {}
		for _, id in ipairs(PLACED[tag] or {}) do
			local ok, msg = pcall(place_one, id, player)
			done[#done + 1] = string.format("%d %s", id, ok and tostring(msg) or ("failed: " .. tostring(msg)))
		end
		log("[GGC] C4 pickup (" .. tag .. "), the crew's charges: " .. table.concat(done, "; "))
	end

	-- The explosion and its play-effect spawn effect files that only the weak floor's own mission uses. When a floor's
	-- fourth charge is counted (before the C4 timer runs out), one that is not loaded has its element switched off and
	-- logged: spawning what is not loaded crashes the engine (the adhesive grenades' sprint unit, 2026-11-18).
	local function check_effects(name)
		for _, e in ipairs(EFFECTS[name]) do
			local ok, loaded = pcall(function()
				return PackageManager:has(Idstring("effect"), Idstring(e.effect))
			end)
			local state = "loaded"
			if not ok then
				state = "not checked (" .. tostring(loaded) .. "), left on"
			elseif not loaded then
				local element = managers.mission:get_element_by_id(e.id)
				if element and element._values then
					element._values.enabled = false
				end
				state = "NOT loaded, its element switched off"
			end
			log(string.format("[GGC] C4 effect %s (element %d): %s", e.effect, e.id, state))
		end
	end

	local function c4_element(name)
		if PICKUPS[name] then
			place(PICKUPS[name])
		elseif name == "c4_inspire" then
			inspire()
		end
		if EFFECTS[name] then
			check_effects(name)
		end
		if LOGGED[name] then
			log("[GGC] " .. LOGGED[name])
		end
	end

	-- Hooked like the red practice: every enabled mission element, by its editor name.
	Hooks:PostHook(base, "on_executed", "GGCPractice_c4", function(self)
		local name = self._editor_name
		if type(name) == "string" and self._values and self._values.enabled then
			local ok, err = pcall(c4_element, name)
			if not ok then
				log("[GGC] C4 block failed on " .. name .. ": " .. tostring(err))
			end
		end
	end)
end
