class_name ColonyTutorial
extends RefCounted

# New colonies use this course. The old Guide still reads older saves.
const FLAG := "colony_tutorial"
const START_RULES := "colony_start_rules"
const PLACEMENT_ASSIST := "course:placement_assist"
const BUILD_TARIFF_FLAG := "course:shared_building_tariff"
const FIRST_DIG := "vesyn_toppled_stones"
const FERRITE_SALE := 50.0
const CITY_HOUSING := 200
const CITY_LV2_HOUSING := 10000
const STEPS := [
	"turn", "zoom", "city", "survey", "residential", "housing", "comms", "energy", "solar",
	"capital_2", "government", "advisor", "inbox", "housing_fill", "solar_fill", "commercial",
	"market", "residential_2", "housing_five", "city_2", "energy_2", "solar_four",
	"science", "lab", "mining", "production", "quarry", "overflow", "warehouse", "civilization",
	"processing", "factory", "first_goods", "wind", "turbine", "habitat_research", "remove_house",
	"habitat", "capital_3", "trade", "sell", "buy", "bureau", "dig", "dig_result", "bolo",
]
const DISTRICTS := {
	"city": DistrictDef.Type.CITY, "residential": DistrictDef.Type.RESIDENTIAL,
	"energy": DistrictDef.Type.GENERATOR, "commercial": DistrictDef.Type.COMMERCIAL,
	"science": DistrictDef.Type.SCIENCE, "production": DistrictDef.Type.MINING,
}
const BUILDINGS := {
	"survey": ["survey_office", "city", 1], "housing": ["low_rise_housing", "residential", 1],
	"comms": ["communications_station", "city", 1], "solar": ["solar_panel", "energy", 1],
	"government": ["government_building", "city", 1],
	"housing_fill": ["low_rise_housing", "residential", 3], "solar_fill": ["solar_panel", "energy", 3],
	"market": ["commercial", "commercial", 1], "housing_five": ["low_rise_housing", "residential", 5],
	"solar_four": ["solar_panel", "energy", 4], "lab": ["field_observatory", "science", 1],
	"quarry": ["surface_quarry", "production", 1], "warehouse": ["warehouse", "production", 1],
	"factory": ["refinery", "production", 1],
	"habitat": ["residential", "residential", 1], "bureau": ["archaeology_bureau", "city", 1],
}
const DISTRICT_LEVELS := {"capital_2": ["city", 2], "residential_2": ["residential", 2],
	"energy_2": ["energy", 2], "capital_3": ["city", 3]}
const RESEARCH := {"mining": "start_production", "civilization": "civilization_studies",
	"processing": "processing_basics", "habitat_research": "neighborhood_building",
	"trade": "trade_access"}
const LENSES := {"residential": "residential", "energy": "energy", "commercial": "commercial",
	"science": "science", "production": "production"}

static func active() -> bool:
	return bool(GameState.story_flags.get(FLAG, false)) and GameState.tutorial_step != "done" \
		and not GameState.showcase_mode

static func placement_assisted() -> bool:
	return active() and bool(GameState.story_flags.get(PLACEMENT_ASSIST, true))

static func building_available(id: String) -> bool:
	return id not in ["survey_office", "communications_station", "government_building", "archaeology_bureau"] \
		or uses_start_rules()

static func uses_start_rules() -> bool:
	return bool(GameState.story_flags.get(START_RULES, false) or GameState.story_flags.get(FLAG, false))

static func facility_ready(id: String) -> bool:
	return not uses_start_rules() or GameState.has_finished_building(GameState.home_planet_seed, id)

## Older guided starts sometimes placed their Energy District on Tundra.
static func allows_legacy_wind_site(pd: PlanetData, poi: POIData) -> bool:
	return pd != null and pd.seed == GameState.home_planet_seed and active() \
		and not GameState.story_flags.has(PLACEMENT_ASSIST) and step() in ["wind", "turbine"] \
		and poi == host(pd, "energy") and float(poi.site_features.get("terrain_tundra", 0.0)) >= 1.0

static func seed_label(seed: int) -> String:
	if seed == GameState.home_planet_seed and GameState.story_flags.get(FLAG, false):
		return SessionPrep.TUTORIAL_SEED_CODE
	return str(seed)

static func city_housing(pd: PlanetData, poi: POIData, pp: PlanetProgress) -> int:
	if GameState.story_flags.get(FLAG, false) and pd.seed == GameState.home_planet_seed and poi == host(pd, "city"):
		return CITY_LV2_HOUSING if Leveling.city_level(pp, poi) >= 2 else CITY_HOUSING
	return Balance.cfg.city_base_pop

static func index() -> int:
	return clampi(int(GameState.story_flags.get("course:index", 0)), 0, STEPS.size() - 1)

static func step() -> String:
	return STEPS[index()]

static func reached(id: String) -> bool:
	return not active() or index() >= STEPS.find(id)

static func acknowledged() -> bool:
	return bool(GameState.story_flags.get("course:confirmed", false))

static func note(id: String) -> void:
	if active() and step() == id and acknowledged():
		GameState.story_flags["course:action:" + id] = true

static func _noted(id: String) -> bool:
	return bool(GameState.story_flags.get("course:action:" + id, false))

static func lens_open(role: String) -> bool:
	if role.is_empty():
		return true
	if not facility_ready("survey_office"):
		return false
	return not active() or not LENSES.values().has(role) or reached(String(LENSES.find_key(role)))

static func note_lens(role: String) -> bool:
	if not active() or not acknowledged() or LENSES.get(step(), "") != role or role.is_empty():
		return false
	var key := "course:lens:" + role
	if GameState.story_flags.has(key):
		return false
	GameState.story_flags[key] = true
	return true

static func permits_district(id: int) -> bool:
	if not active():
		return true
	var current := step()
	if not acknowledged() or int(DISTRICTS.get(current, -1)) != id:
		return false
	if LENSES.has(current) and not GameState.story_flags.has("course:lens:" + String(LENSES[current])):
		return false
	return current != "commercial" or _noted("commercial")

static func permits_research(id: String) -> bool:
	return not active() or (acknowledged() and research_for_step(step()) == id)

static func research_for_step(id: String) -> String:
	if id == "wind":
		return "wind_power" if _grid_building(GameState.get_home_planet()) == "wind_turbine" else "solar_matrix"
	return String(RESEARCH.get(id, ""))

static func allows_ui(which: String) -> bool:
	if not active():
		if which == "companions":
			return facility_ready("government_building")
		if which == "inbox" or which == "log":
			return facility_ready("communications_station")
		return true
	match which:
		"tree": return reached("mining")
		"trade": return reached("sell")
		"companions": return reached("advisor")
		"inbox": return reached("inbox")
		"log": return reached("bolo")
	return false

static func resource_open(id: String) -> bool:
	if not active():
		return true
	match id:
		"credits": return true
		"population": return reached("housing")
		"energy": return reached("energy")
		"science": return reached("lab")
		"raw": return reached("quarry")
		"goods": return reached("factory")
	return false

static func host(pd: PlanetData, kind: String) -> POIData:
	if pd == null:
		return null
	for p: POIData in pd.custom_pois:
		if p.is_orbital():
			continue
		if p.is_city() and kind == "city":
			return p
		var def := ProductionManager.district_def(p)
		if def != null and def.id == DISTRICTS.get(kind, -1):
			return p
	return null

static func count(pp: PlanetProgress, poi: POIData, id: String, finished := false) -> int:
	if pp == null or poi == null:
		return 0
	var n := 0
	for b: Dictionary in pp.buildings_in_district(poi.label):
		if b.get("building_id", "") == id and (not finished or not b.get("constructing", false)):
			n += int(b.get("amount", 1))
	return n

static func _grid_building(pd: PlanetData) -> String:
	var energy := host(pd, "energy")
	var turbine := BuildingDef.find("wind_turbine")
	if energy != null and turbine != null and turbine.site_block_reason(energy, pd).is_empty():
		return "wind_turbine"
	return "solar_matrix"

static func _building_for_step(pd: PlanetData, id: String) -> Array:
	if id == "turbine":
		return [_grid_building(pd), "energy", 1]
	return BUILDINGS.get(id, [])

static func build_limit(pd: PlanetData, poi: POIData, id: String) -> int:
	if not active():
		return 999
	var spec := _building_for_step(pd, step())
	if not acknowledged() or spec.is_empty() or spec[0] != id or poi == null or poi != host(pd, spec[1]):
		return 0
	if step() in ["housing_fill", "solar_fill"] and not _noted(step()):
		return 0
	return maxi(0, int(spec[2]) - count(GameState.get_planet(pd.seed), poi, id))

static func permits_remove(entry: Dictionary) -> bool:
	return not active() or (step() == "remove_house" and acknowledged() and not _noted("remove_house") \
		and entry.get("building_id", "") == "low_rise_housing" and not entry.get("constructing", false))

static func permits_level(pd: PlanetData, poi: POIData, city_level: bool) -> bool:
	if not active():
		return true
	if not acknowledged():
		return false
	var pp := GameState.get_planet(pd.seed)
	if city_level:
		return step() == "city_2" and Leveling.city_level(pp, poi) == 1
	var spec: Array = DISTRICT_LEVELS.get(step(), [])
	return not spec.is_empty() and poi == host(pd, spec[0]) \
		and int(pp.district_levels.get(poi.label, 1)) < int(spec[1])

static func trade_limit(id: String, selling: bool, quantity: float) -> float:
	if not active():
		return quantity
	if not acknowledged():
		return 0.0
	if step() == "sell" and selling and id == "ferrite":
		return minf(quantity, maxf(0.0, FERRITE_SALE - _trade_amount("sell", id)))
	if step() == "buy" and id == "goods":
		if not selling:
			return minf(quantity, _goods_to_buy())
		if Trade.room(id) < 1.0 and _trade_amount("buy", id) <= 0.0:
			return minf(quantity, 2.0)
	return 0.0

static func _trade_amount(kind: String, id: String) -> float:
	var total := 0.0
	for e: Dictionary in GameState.trade_log:
		if e.get("kind") == kind and e.get("id") == id and e.get("source") == "manual":
			total += float(e.get("qty", 0.0))
	return total

static func _goods_to_buy() -> float:
	var pd := GameState.get_home_planet()
	var pp := GameState.get_planet(pd.seed) if pd != null else null
	var bought := _trade_amount("buy", "goods")
	return maxf(ceilf(_bureau_goods_target(pd, pp) - Trade.stock("goods")), 1.0 if bought <= 0.0 else 0.0)

static func _bureau_goods_target(pd: PlanetData, pp: PlanetProgress) -> float:
	var bureau_cost := _building_cost(pd, pp, BUILDINGS["bureau"])
	return float(bureau_cost.get(Economy.GOODS, 0.0)) + 2.0

static func _building_cost(pd: PlanetData, pp: PlanetProgress, s: Array) -> Dictionary:
	var poi := host(pd, s[1])
	var b := BuildingDef.find(s[0])
	if poi == null or b == null:
		return {}
	var cost := Economy.building_full_cost(pp, b, poi.label, maxi(0, int(s[2]) - count(pp, poi, s[0])))
	if s[0] in ["wind_turbine", "solar_matrix"]:
		cost["goods"] = float(cost.get("goods", 0.0)) + float(b.inputs.get("goods", 0.0))
	elif s[0] == "residential":
		cost["goods"] = float(cost.get("goods", 0.0)) + 2.0
	elif s[0] == "refinery":
		cost["ferrite"] = float(cost.get("ferrite", 0.0)) + 4.0
	return cost

static func _cost(pd: PlanetData, pp: PlanetProgress, id: String) -> Dictionary:
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		return _building_cost(pd, pp, building)
	if DISTRICTS.has(id):
		var parent := host(pd, "city")
		return DistrictDef.placement_full_cost(DistrictDef.find(DISTRICTS[id]), pd, parent.label if parent else "")
	if DISTRICT_LEVELS.has(id):
		return {"credits": Leveling.district_level_credits(int(DISTRICT_LEVELS[id][1]) - 1)}
	var research := research_for_step(id)
	if not research.is_empty():
		return {"science": SkillTree.get_next_cost(research)}
	match id:
		"city_2": return {"credits": Leveling.city_level_credits(2)}
		"sell": return {"ferrite": FERRITE_SALE + 4.0}
		"buy": return {"credits": Trade.buy_cost("goods", _goods_to_buy())}
		"first_goods": return {} if Trade.stock("goods") > 0.0 else {"ferrite": 4.0}
		"dig":
			var site := Excavations.find_site(FIRST_DIG)
			return Excavations.cost_of(site) if site != null else {}
		"bolo": return {"credits": GameState.early_appoint_cost()}
	return {}

static func _missing(cost: Dictionary) -> Dictionary:
	var short := {}
	for id: String in cost:
		var gap := float(cost[id]) - Economy.payable_amount(id)
		if gap > 0.0001:
			short[id] = gap
	return short

static func _done(pd: PlanetData, pp: PlanetProgress, id: String) -> bool:
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		var poi := host(pd, building[1])
		if id == "turbine":
			return count(pp, poi, "wind_turbine", true) > 0 or count(pp, poi, "solar_matrix", true) > 0
		return count(pp, poi, building[0], true) >= int(building[2])
	if DISTRICTS.has(id):
		var poi := host(pd, id)
		return poi != null and not poi.constructing
	if DISTRICT_LEVELS.has(id):
		var s: Array = DISTRICT_LEVELS[id]
		var poi := host(pd, s[0])
		return poi != null and int(pp.district_levels.get(poi.label, 1)) >= int(s[1])
	var research := research_for_step(id)
	if not research.is_empty():
		return SkillTree.is_unlocked(research)
	match id:
		"city_2":
			var city := host(pd, "city")
			return city != null and Leveling.city_level(pp, city) >= 2
		"advisor": return not GameState.active_advisor.is_empty()
		"first_goods": return Trade.stock("goods") >= 1.0
		"sell": return _trade_amount("sell", "ferrite") >= FERRITE_SALE
		"buy": return _trade_amount("buy", "goods") > 0.0 and Trade.stock("goods") >= _bureau_goods_target(pd, pp)
		"dig": return GameState.excavations_digging.has(FIRST_DIG) or Excavations.is_done(FIRST_DIG)
		"dig_result": return Excavations.is_done(FIRST_DIG) and GameState.unlocked_advisors.has("bolo")
		"bolo": return GameState.active_advisor == "bolo"
	return _noted(id)

static func tick(view: Node) -> void:
	if not active() or not is_instance_valid(view) or not view.has_method("_maybe_require_first_city") \
			or Narrative.is_busy() or view.get_tree().paused:
		return
	var pd := GameState.get_home_planet()
	if pd == null:
		return
	var pp := GameState.get_planet(pd.seed)
	var id := step()
	var building := _building_for_step(pd, id)
	if id == "turn" and not acknowledged() and not Narrative.has_played("opening_arrival"):
		var opening := Narrative.scene_lines("opening_arrival")
		if not opening.is_empty():
			Narrative.play("opening_arrival", {"id": "opening_arrival", "lines": opening, "pause": false})
			return
	if id == "dig_result" and Excavations.is_done(FIRST_DIG) and GameState.bolo_intro_route.is_empty():
		Excavations.play_bolo_excavation()
		return
	# An older save can already be at construction after buying only Wind Power.
	if id == "turbine" and not _done(pd, pp, id) and not SkillTree.is_unlocked(research_for_step("wind")):
		GameState.story_flags["course:index"] = STEPS.find("wind")
		GameState.story_flags["course:confirmed"] = false
		view.call("_refresh_colony_course")
		GameState.save()
		return
	# A previously confirmed construction step was funded at the old price.
	if acknowledged() and not building.is_empty() and not GameState.story_flags.has(BUILD_TARIFF_FLAG):
		if not _done(pd, pp, id) and not _missing(_cost(pd, pp, id)).is_empty():
			GameState.story_flags["course:confirmed"] = false
		GameState.story_flags[BUILD_TARIFF_FLAG] = true
		GameState.save()
	if acknowledged():
		if _done(pd, pp, id):
			if id == "mining" and SkillTreeView.is_open:
				return
			if id == "comms":
				NewsFeed.post_story("first_surface_transmission")
			if id == "bolo":
				for event: String in ["city_founded", "building_completed", "research_completed", "excavation_ready"]:
					GameState.story_flags["bark:" + event] = true
				GameState.tutorial_step = "done"
				SettingsManager.tutorial_ever_done = true
				SettingsManager.save_settings()
				GameState._complete_advisor_roster()
				NewsFeed.post_story("first_government_handover")
			else:
				GameState.story_flags["course:index"] = index() + 1
				GameState.story_flags["course:confirmed"] = false
			if id == "buy" and TradePanel.is_open:
				HUDManager.toggle_trade_panel()
			if not research_for_step(id).is_empty() and SkillTreeView.is_open:
				HUDManager._try_close_skill_tree()
			view.call("_refresh_colony_course")
			_play_completion_line(id)
			GameState.save()
			return
		_open_action(view, id)
		return
	var lines := _dialogue_lines(pd, pp, id)
	if lines.is_empty():
		lines = [["", id.replace("_", " ").capitalize()]]
	var short := _missing(_cost(pd, pp, id))
	if not short.is_empty():
		var supplies := Narrative.scene_lines("tutorial_supplies", [_supply_branch(id)])
		if not supplies.is_empty():
			supplies[0][1] += "\n" + Narrative.amounts_text(short)
			lines.append_array(supplies)
	Narrative.play("colony_tutorial", {"id": "course:" + id, "lines": lines, "once": false,
		"on_done": func(_exit: String) -> void:
			if not active() or step() != id:
				return
			var supplies := _missing(_cost(pd, pp, id))
			for resource: String in supplies:
				Economy.add(resource, float(supplies[resource]))
			if not supplies.is_empty():
				Narrative.log_event(Narrative.ui("log.tutorial_supplies", {"amounts": Narrative.amounts_text(supplies)}))
			GameState.story_flags[BUILD_TARIFF_FLAG] = true
			GameState.story_flags["course:confirmed"] = true
			GameState.save()
			_open_action(view, id)
			_focus_action(view, pd, id)})

static func _dialogue_lines(pd: PlanetData, pp: PlanetProgress, id: String) -> Array:
	var branches: Array = []
	var tokens := {}
	match id:
		"city":
			branches.append("assisted" if placement_assisted() else "unassisted")
		"inbox", "bolo":
			branches.append("mother_superior" if GameState.active_advisor == "mother_superior" else "high_father")
		"housing_fill":
			branches.append("housing_short" if Economy.free_population(pd, pp) < 0 else "housing_covered")
		"energy", "solar_fill":
			var power := ProductionManager.get_global_energy_split()
			branches.append("grid_deficit" if power.y > power.x + 0.001 else "grid_covered")
		"wind", "turbine":
			branches.append(_grid_building(pd))
		"overflow":
			tokens["capacity"] = Economy.fmt(Economy.cap("ferrite"))
		"first_goods":
			var factory := BuildingDef.find("refinery")
			tokens["ferrite_input"] = Economy.fmt(float(factory.inputs.get("ferrite", 4.0)))
		"sell":
			tokens["ferrite_sale"] = Economy.fmt(FERRITE_SALE)
		"buy":
			if Trade.room("goods") < 1.0:
				branches.append("goods_full")
	return Narrative.scene_lines("tutorial_" + id, branches, tokens)

static func _play_completion_line(id: String) -> void:
	var scene := ""
	var branches: Array = []
	match id:
		"advisor":
			scene = "advisor_appointment"
			branches = [GameState.active_advisor]
		"housing_five":
			scene = "tutorial_settler_arrival"
			branches = ["after_housing_five"]
		"habitat":
			if not ProductionManager.has_running_facility("residential"):
				return
			scene = "tutorial_settler_arrival"
			branches = ["after_habitat"]
		"bolo":
			scene = "tutorial_bolo_handover"
	if not scene.is_empty():
		var lines := Narrative.scene_lines(scene, branches)
		if not lines.is_empty():
			Narrative.play(scene, {"id": "course:completed:" + id, "lines": lines})

static func _supply_branch(id: String) -> String:
	if id == "factory":
		return "factory_shortfall"
	if id == "buy":
		return "trade_shortfall"
	if id == "bolo":
		return "handover_shortfall"
	if not research_for_step(id).is_empty():
		return "research_shortfall"
	return "missing_resources"

static func _focus_action(view: Node, pd: PlanetData, id: String) -> void:
	if not is_instance_valid(view):
		return
	if id in ["housing_fill", "solar_fill", "commercial"]:
		Inbox.open()
		return
	var poi: POIData
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		poi = host(pd, building[1])
	elif DISTRICT_LEVELS.has(id):
		poi = host(pd, DISTRICT_LEVELS[id][0])
	elif DISTRICTS.has(id) or id == "city_2":
		poi = host(pd, "city")
	if poi != null:
		view.call("_open_tutorial_district", poi.label, not building.is_empty() or DISTRICT_LEVELS.has(id))
	if id == "dig" or id == "dig_result":
		Inbox.open()

static func _open_action(view: Node, id: String) -> void:
	if not is_instance_valid(view):
		return
	match id:
		"city": view.call("_maybe_require_first_city")
		"advisor": view.call("_choose_tutorial_advisor")
		"overflow":
			if not _noted("overflow"):
				var before := Trade.stock("ferrite")
				var delivery := maxf(2.0, 22.0 - before)
				GameState.add_resource("ferrite", delivery)
				var lost := before + delivery - Trade.stock("ferrite")
				if lost > 0.0001:
					NewsFeed.post_story("ferrite_overflow", {"lost_ferrite": Economy.fmt(lost)})
				note("overflow")

static func notifications() -> Array:
	if not active() or not reached("inbox"):
		return []
	var pd := GameState.get_home_planet()
	if pd == null:
		return []
	var pp := GameState.get_planet(pd.seed)
	var rows: Array = []
	var housing := host(pd, "residential")
	var energy := host(pd, "energy")
	var city := host(pd, "city")
	if Economy.free_population(pd, pp) < 0 and housing != null:
		rows.append(_notification_row("population", "population", housing))
	var power := ProductionManager.get_global_energy_split()
	if power.y > power.x + 0.001 and energy != null:
		rows.append(_notification_row("energy", "energy", energy))
	if energy != null and not reached("commercial") and pp.slots_used_in_district(energy.label) < 3:
		rows.append(_notification_row("energy_slot", "energy", energy))
	if housing != null and not reached("solar_fill") and pp.slots_used_in_district(housing.label) < 3:
		rows.append(_notification_row("housing_slot", "population", housing))
	if city != null and not reached("market") and Leveling.city_district_count(pd, city) < 3:
		rows.append(_notification_row("city_slot", "city", city))
	return rows

static func _notification_row(id: String, icon: String, poi: POIData) -> Dictionary:
	var key := "notice.course." + id
	return {"id": "course:" + id, "kind": "warn", "icon": icon,
		"title": Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, key + ".title"),
		"text": Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, key + ".body"),
		"act": {"course": id, "district": poi.label}}

static func allows_notification(id: String) -> bool:
	match step():
		"housing_fill": return id in ["population", "housing_slot"]
		"solar_fill": return id in ["energy", "energy_slot"]
		"commercial": return id == "city_slot"
	return true
